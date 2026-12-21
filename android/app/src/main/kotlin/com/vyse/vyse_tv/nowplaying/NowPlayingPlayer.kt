package com.vyse.vyse_tv.nowplaying

import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

@OptIn(UnstableApi::class)
class NowPlayingPlayer(looper: Looper) : SimpleBasePlayer(looper) {

  fun changed() = invalidateState()

  override fun getState(): State {
    val s = NowPlayingBridge.state
    if (s == null || s.items.isEmpty()) {
      return State.Builder()
        .setAvailableCommands(Player.Commands.EMPTY)
        .setPlaybackState(Player.STATE_IDLE)
        .build()
    }
    val book = s.kind == "book"
    val index = s.index.coerceIn(0, s.items.size - 1)
    val playlist = s.items.mapIndexed { i, item ->
      val durationMs = if (i == index && s.durationMs > 0) s.durationMs else item.durationMs
      MediaItemData.Builder("${s.kind}/$i/${item.id}")
        .setMediaItem(
          MediaItem.Builder()
            .setMediaId(item.id)
            .setMediaMetadata(metadata(item, book))
            .build(),
        )
        .setDurationUs(if (durationMs > 0) durationMs * 1000 else C.TIME_UNSET)
        .setIsSeekable(durationMs > 0)
        .build()
    }
    val commands = Player.Commands.Builder().addAll(
      Player.COMMAND_PLAY_PAUSE,
      Player.COMMAND_STOP,
      Player.COMMAND_RELEASE,
      Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
      Player.COMMAND_GET_METADATA,
      Player.COMMAND_GET_TIMELINE,
      Player.COMMAND_SEEK_TO_MEDIA_ITEM,
      Player.COMMAND_SEEK_TO_DEFAULT_POSITION,
      Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
      Player.COMMAND_SEEK_BACK,
      Player.COMMAND_SEEK_FORWARD,
      Player.COMMAND_SEEK_TO_PREVIOUS,
    )
    if (s.canNext) commands.addAll(Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
    if (s.canPrevious) commands.add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
    if (book) {
      commands.add(Player.COMMAND_SET_SPEED_AND_PITCH)
    } else {
      commands.addAll(Player.COMMAND_SET_REPEAT_MODE, Player.COMMAND_SET_SHUFFLE_MODE)
    }
    val position = currentPositionMs(s)
    return State.Builder()
      .setAvailableCommands(commands.build())
      .setPlaylist(playlist)
      .setCurrentMediaItemIndex(index)
      .setPlayWhenReady(s.playing, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
      .setPlaybackState(
        when {
          s.ended -> Player.STATE_ENDED
          s.buffering -> Player.STATE_BUFFERING
          else -> Player.STATE_READY
        },
      )
      .setContentPositionMs(
        if (s.playing && !s.buffering) {
          PositionSupplier.getExtrapolating(position, s.speed)
        } else {
          PositionSupplier.getConstant(position)
        },
      )
      .setPlaybackParameters(PlaybackParameters(s.speed))
      .setRepeatMode(s.repeat)
      .setShuffleModeEnabled(s.shuffle)
      .setSeekBackIncrementMs(if (book) 30_000 else 10_000)
      .setSeekForwardIncrementMs(if (book) 30_000 else 10_000)
      .build()
  }

  private fun metadata(item: NowPlayingBridge.Item, book: Boolean): MediaMetadata =
    MediaMetadata.Builder()
      .setTitle(item.title)
      .setDisplayTitle(item.title)
      .setArtist(item.artist.ifBlank { null })
      .setAlbumTitle(item.album.ifBlank { null })
      .setArtworkUri(item.art?.let(Uri::parse))
      .setMediaType(if (book) MediaMetadata.MEDIA_TYPE_AUDIO_BOOK_CHAPTER else MediaMetadata.MEDIA_TYPE_MUSIC)
      .setIsPlayable(true)
      .setIsBrowsable(false)
      .build()


  override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
    NowPlayingBridge.optimistic { it.copy(playing = playWhenReady) }
    NowPlayingBridge.send(if (playWhenReady) "play" else "pause")
    return Futures.immediateVoidFuture()
  }

  override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
    val s = NowPlayingBridge.state ?: return Futures.immediateVoidFuture()
    val to = if (positionMs == C.TIME_UNSET || positionMs < 0) 0L else positionMs
    if (mediaItemIndex != C.INDEX_UNSET && mediaItemIndex != s.index) {
      NowPlayingBridge.optimistic { it.copy(index = mediaItemIndex, positionMs = 0, durationMs = 0) }
      NowPlayingBridge.send("skipTo", mediaItemIndex)
    } else {
      NowPlayingBridge.optimistic { it.copy(positionMs = to) }
      NowPlayingBridge.send("seek", to)
    }
    return Futures.immediateVoidFuture()
  }

  override fun handleStop(): ListenableFuture<*> {
    NowPlayingBridge.optimistic { it.copy(playing = false) }
    NowPlayingBridge.send("pause")
    return Futures.immediateVoidFuture()
  }

  override fun handleSetRepeatMode(repeatMode: Int): ListenableFuture<*> {
    NowPlayingBridge.optimistic { it.copy(repeat = repeatMode) }
    NowPlayingBridge.send("repeat", repeatMode)
    return Futures.immediateVoidFuture()
  }

  override fun handleSetShuffleModeEnabled(shuffleModeEnabled: Boolean): ListenableFuture<*> {
    NowPlayingBridge.optimistic { it.copy(shuffle = shuffleModeEnabled) }
    NowPlayingBridge.send("shuffle", shuffleModeEnabled)
    return Futures.immediateVoidFuture()
  }

  override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters): ListenableFuture<*> {
    NowPlayingBridge.optimistic { it.copy(speed = playbackParameters.speed) }
    NowPlayingBridge.send("speed", playbackParameters.speed.toDouble())
    return Futures.immediateVoidFuture()
  }

  override fun handleRelease(): ListenableFuture<*> = Futures.immediateVoidFuture()

  companion object {
    fun currentPositionMs(s: NowPlayingBridge.State): Long {
      var at = s.positionMs
      if (s.playing && !s.buffering) at += ((SystemClock.elapsedRealtime() - s.positionAt) * s.speed).toLong()
      if (s.durationMs > 0 && at > s.durationMs) at = s.durationMs
      return at.coerceAtLeast(0)
    }
  }
}
