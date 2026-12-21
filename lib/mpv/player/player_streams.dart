import '../models.dart';

class PlayerSourceStarted {
  const PlayerSourceStarted(this.sourceId);

  final int sourceId;
}

class PlayerSourceReady {
  const PlayerSourceReady({required this.sourceId, required this.position});

  final int sourceId;
  final Duration position;
}

class PlayerSourceFailed {
  const PlayerSourceFailed(this.sourceId);

  final int sourceId;
}

class PlayerStreams {
  final Stream<bool> playing;

  final Stream<bool> completed;

  final Stream<bool> buffering;

  final Stream<Duration> position;

  final Stream<Duration?> playheadJump;

  final Stream<Duration> duration;

  final Stream<bool> seekable;

  final Stream<Duration> buffer;

  final Stream<double> volume;

  final Stream<double> rate;

  final Stream<Tracks> tracks;

  final Stream<TrackSelection> track;

  final Stream<PlayerLog> log;

  final Stream<PlayerError> error;

  final Stream<AudioDevice> audioDevice;

  final Stream<List<AudioDevice>> audioDevices;

  final Stream<void> playbackRestart;

  final Stream<void> fileLoaded;

  final Stream<void> fileStarted;

  final Stream<void> fileLoadFailed;

  final Stream<PlayerSourceStarted> sourceStarted;

  final Stream<PlayerSourceReady> sourceReady;

  final Stream<PlayerSourceFailed> sourceFailed;

  final Stream<void> primaryMediaReady;

  final Stream<void> demuxerProgress;

  final Stream<void> hdrOutputChanged;

  final Stream<List<BufferRange>> bufferRanges;

  final Stream<void> backendSwitched;

  final Stream<String> trackTransition;

  const PlayerStreams({
    required this.playing,
    required this.completed,
    required this.buffering,
    required this.position,
    required this.duration,
    required this.seekable,
    required this.buffer,
    required this.volume,
    required this.rate,
    required this.tracks,
    required this.track,
    required this.log,
    required this.error,
    required this.audioDevice,
    required this.audioDevices,
    required this.bufferRanges,
    required this.playbackRestart,
    this.playheadJump = const Stream<Duration?>.empty(),
    this.fileLoaded = const Stream<void>.empty(),
    this.fileStarted = const Stream<void>.empty(),
    this.fileLoadFailed = const Stream<void>.empty(),
    this.sourceStarted = const Stream<PlayerSourceStarted>.empty(),
    this.sourceReady = const Stream<PlayerSourceReady>.empty(),
    this.sourceFailed = const Stream<PlayerSourceFailed>.empty(),
    this.primaryMediaReady = const Stream<void>.empty(),
    this.demuxerProgress = const Stream<void>.empty(),
    this.hdrOutputChanged = const Stream<void>.empty(),
    required this.backendSwitched,
    this.trackTransition = const Stream<String>.empty(),
  });
}
