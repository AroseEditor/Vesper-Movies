package io.github.anilbeesetti.nextlib.media3ext.ffdecoder;

import android.view.Surface;

import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.ColorInfo;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.util.Assertions;
import androidx.media3.common.util.CodecSpecificDataUtil;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.common.util.Util;
import androidx.media3.decoder.DecoderInputBuffer;
import androidx.media3.decoder.VideoDecoderOutputBuffer;

import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;

@UnstableApi
final class FfmpegVideoDecoder extends
        DrainingDecoder<DecoderInputBuffer, VideoDecoderOutputBuffer, FfmpegDecoderException> {

    private static final int VIDEO_DECODER_SUCCESS = 0;
    private static final int VIDEO_DECODER_ERROR_INVALID_DATA = -1;
    private static final int VIDEO_DECODER_ERROR_OTHER = -2;
    private static final int VIDEO_DECODER_TRY_AGAIN = -3;
    private static final int VIDEO_DECODER_END_OF_STREAM = -4;

    private final String codecName;
    private long nativeContext;
    private boolean draining;
    private boolean firstSamplePending;
    private final Format format;
    private List<VideoDecoderOutputBuffer> outputBuffers;
    @Nullable
    private final byte[] extraData;
    private final int rotationDegrees;

    @C.VideoOutputMode
    private volatile int outputMode;

    public FfmpegVideoDecoder(int numInputBuffers, int numOutputBuffers, int initialInputBufferSize, int threads, Format format) throws FfmpegDecoderException {
        super(new DecoderInputBuffer[numInputBuffers], new VideoDecoderOutputBuffer[numOutputBuffers]);

        if (!FfmpegLibrary.isAvailable()) {
            throw new FfmpegDecoderException("Failed to load decoder native library.");
        }
        this.format = format;
        String mimeType = Assertions.checkNotNull(getDecoderMimeType(format));
        codecName = Assertions.checkNotNull(FfmpegLibrary.getCodecName(mimeType));
        extraData = getExtraData(mimeType, format.initializationData);
        int rotation = format.rotationDegrees % 360;
        rotationDegrees = rotation % 90 == 0 ? (rotation + 360) % 360 : 0;
        nativeContext = ffmpegInitialize(codecName, extraData, threads, format.width, format.height, hasHdr10ColorInfo(format.colorInfo));
        if (nativeContext == 0) {
            throw new FfmpegDecoderException("Failed to initialize decoder.");
        }
        setInitialInputBufferSize(initialInputBufferSize);
    }

    @Nullable
    static String getDecoderMimeType(Format format) {
        if (MimeTypes.VIDEO_DOLBY_VISION.equals(format.sampleMimeType)
                && hasHdr10ColorInfo(format.colorInfo)) {
            var profile = CodecSpecificDataUtil.getCodecProfileAndLevel(format);
            if (profile != null && profile.first == android.media.MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvheDtb) {
                return MimeTypes.VIDEO_H265;
            }
        }
        return format.sampleMimeType;
    }

    private static boolean hasHdr10ColorInfo(@Nullable ColorInfo colorInfo) {
        return colorInfo != null && colorInfo.colorSpace == C.COLOR_SPACE_BT2020
                && colorInfo.colorTransfer == C.COLOR_TRANSFER_ST2084
                && colorInfo.colorRange == C.COLOR_RANGE_LIMITED;
    }

    @Nullable
    private static byte[] getExtraData(String mimeType, List<byte[]> initializationData) {
        if (initializationData.isEmpty()) return null;
        switch (mimeType) {
            case MimeTypes.VIDEO_H264 -> {
                byte[] sps = initializationData.get(0);
                byte[] pps = initializationData.get(1);
                byte[] extraData = new byte[sps.length + pps.length];
                System.arraycopy(sps, 0, extraData, 0, sps.length);
                System.arraycopy(pps, 0, extraData, sps.length, pps.length);
                return extraData;
            }
            case MimeTypes.VIDEO_H265, MimeTypes.VIDEO_MP4V, "video/x-ms-wmv2", MimeTypes.VIDEO_VC1 -> {
                return initializationData.get(0);
            }
            default -> {
                return null;
            }
        }
    }

    @Override
    public String getName() {
        return "ffmpeg" + FfmpegLibrary.getVersion() + "-" + codecName;
    }

    public void setOutputMode(@C.VideoOutputMode int outputMode) {
        this.outputMode = outputMode;
    }

    @Override
    protected DecoderInputBuffer createInputBuffer() {
        return new DecoderInputBuffer(DecoderInputBuffer.BUFFER_REPLACEMENT_MODE_DIRECT, FfmpegLibrary.getInputBufferPaddingSize());
    }

    @Override
    protected VideoDecoderOutputBuffer createOutputBuffer() {
        if (outputBuffers == null) outputBuffers = new ArrayList<>();
        VideoDecoderOutputBuffer outputBuffer = new FfmpegVideoDecoderOutputBuffer(this::releaseOutputBuffer);
        outputBuffers.add(outputBuffer);
        return outputBuffer;
    }

    @Override
    protected void releaseOutputBuffer(VideoDecoderOutputBuffer outputBuffer) {
        synchronized (outputBuffers) {
            releaseNativeFrame(outputBuffer);
        }
        super.releaseOutputBuffer(outputBuffer);
    }

    private void releaseNativeFrame(VideoDecoderOutputBuffer outputBuffer) {
        if (outputBuffer.decoderPrivate != 0) {
            ffmpegReleaseFrame(outputBuffer.decoderPrivate);
            outputBuffer.decoderPrivate = 0;
        }
    }

    @Override
    protected FfmpegDecoderException createUnexpectedDecodeException(Throwable error) {
        return new FfmpegDecoderException("Unexpected decode error", error);
    }

    @Override
    protected boolean decode(DecoderInputBuffer inputBuffer, VideoDecoderOutputBuffer outputBuffer, boolean reset)
            throws FfmpegDecoderException {
        if (reset) {
            nativeContext = ffmpegReset(nativeContext);
            draining = false;
            firstSamplePending = false;
            if (nativeContext == 0) {
                throw new FfmpegDecoderException("Error resetting (see logcat).");
            }
        }
        firstSamplePending |= inputBuffer.isFirstSample();
        if (!draining) {
            ByteBuffer inputData = inputBuffer.isEndOfStream() ? null : Util.castNonNull(inputBuffer.data);
            int inputSize = inputData == null ? 0 : inputData.limit();
            int result = ffmpegSendPacket(nativeContext, inputData, inputSize, inputBuffer.timeUs);
            if (result == VIDEO_DECODER_ERROR_INVALID_DATA) return false;
            if (result != VIDEO_DECODER_SUCCESS) {
                throw new FfmpegDecoderException("ffmpegSendPacket error (see logcat).");
            }
            draining = inputBuffer.isEndOfStream();
        }

        int result = ffmpegReceiveFrame(nativeContext, outputMode, outputBuffer, rotationDegrees);
        if (result == VIDEO_DECODER_TRY_AGAIN) {
            if (draining) throw new FfmpegDecoderException("Decoder requested input after EOS.");
            return false;
        }
        if (result == VIDEO_DECODER_END_OF_STREAM) {
            if (!draining) throw new FfmpegDecoderException("Unexpected decoder EOF.");
            outputBuffer.addFlag(C.BUFFER_FLAG_END_OF_STREAM);
            return true;
        }
        if (result != VIDEO_DECODER_SUCCESS) {
            throw new FfmpegDecoderException("ffmpegReceiveFrame error (see logcat).");
        }
        outputBuffer.format = format;
        if (firstSamplePending) {
            outputBuffer.addFlag(C.BUFFER_FLAG_FIRST_SAMPLE);
            firstSamplePending = false;
        }
        return true;
    }

    @Override
    public void release() {
        super.release();
        synchronized (outputBuffers) {
            for (VideoDecoderOutputBuffer outputBuffer : outputBuffers) {
                releaseNativeFrame(outputBuffer);
            }
            ffmpegRelease(nativeContext);
            nativeContext = 0;
        }
    }

    public void renderToSurface(VideoDecoderOutputBuffer outputBuffer, Surface surface)
            throws FfmpegDecoderException {
        if (outputBuffer.mode != C.VIDEO_OUTPUT_MODE_SURFACE_YUV) {
            throw new FfmpegDecoderException("Invalid output mode.");
        }
        if (ffmpegRenderFrame(
                nativeContext, surface,
                outputBuffer, outputBuffer.width, outputBuffer.height,
                rotationDegrees) == VIDEO_DECODER_ERROR_OTHER) {
            throw new FfmpegDecoderException("Buffer render error: ");
        }
    }

    private native long ffmpegInitialize(
            String codecName, @Nullable byte[] extraData, int threads, int width, int height, boolean hdr10);

    private native long ffmpegReset(long context);

    private native void ffmpegRelease(long context);

    private native void ffmpegReleaseFrame(long frame);

    private native int ffmpegRenderFrame(
            long context, Surface surface, VideoDecoderOutputBuffer outputBuffer,
            int displayedWidth,
            int displayedHeight, int rotationDegrees);

    private native int ffmpegSendPacket(long context, @Nullable ByteBuffer encodedData, int length,
                                        long inputTime);

    private native int ffmpegReceiveFrame(
            long context, int outputMode, VideoDecoderOutputBuffer outputBuffer,
            int rotationDegrees);

}
