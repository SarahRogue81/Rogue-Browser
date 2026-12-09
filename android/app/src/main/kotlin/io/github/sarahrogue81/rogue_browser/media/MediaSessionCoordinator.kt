package io.github.sarahrogue81.rogue_browser.media

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import org.json.JSONObject

class MediaSessionCoordinator(
    private val context: Context,
    private val controlAction: (String) -> Unit,
    private val onStateChanged: (Map<String, Any?>) -> Unit,
) {
    private val appContext = context.applicationContext
    private val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    private val mediaSession = MediaSession(
        appContext,
        "RogueBrowserMedia_${System.identityHashCode(this)}",
    )

    private var audioFocusRequest: AudioFocusRequest? = null
    private var disposed = false

    @Volatile
    private var isPlaying: Boolean = false

    @Volatile
    private var isMuted: Boolean = false

    @Volatile
    private var isFullscreen: Boolean = false

    @Volatile
    private var isInPip: Boolean = false

    @Volatile
    private var hasAudio: Boolean = false

    @Volatile
    private var hasVideo: Boolean = false

    @Volatile
    private var title: String? = null

    @Volatile
    private var artist: String? = null

    @Volatile
    private var artworkUrl: String? = null

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            -> {
                if (isPlaying) {
                    controlAction("pause")
                }
            }
        }
    }

    init {
        mediaSession.setCallback(object : MediaSession.Callback() {
            override fun onPlay() {
                if (!disposed) {
                    controlAction("play")
                }
            }

            override fun onPause() {
                if (!disposed) {
                    controlAction("pause")
                }
            }

            override fun onStop() {
                if (!disposed) {
                    controlAction("stop")
                }
            }
        })
    }

    fun updateFromJs(stateJson: String?) {
        if (disposed || stateJson.isNullOrBlank()) return
        val obj = try {
            JSONObject(stateJson)
        } catch (_: Exception) {
            return
        }

        isPlaying = obj.optBoolean("isPlaying", false)
        isMuted = obj.optBoolean("isMuted", false)
        hasAudio = obj.optBoolean("hasAudio", false)
        hasVideo = obj.optBoolean("hasVideo", false)
        title = obj.optString("title", "").takeIf { it.isNotBlank() }
        artist = obj.optString("artist", "").takeIf { it.isNotBlank() }
        artworkUrl = obj.optString("artworkUrl", "").takeIf { it.isNotBlank() }

        syncSessionAndService()
        onStateChanged(currentStateMap())
    }

    fun setFullscreen(fullscreen: Boolean) {
        if (disposed || isFullscreen == fullscreen) return
        isFullscreen = fullscreen
        onStateChanged(currentStateMap())
    }

    fun setInPip(inPip: Boolean) {
        if (disposed || isInPip == inPip) return
        isInPip = inPip
        onStateChanged(currentStateMap())
    }

    fun hasActiveVideo(): Boolean = hasVideo && isPlaying

    fun togglePlayPause() {
        if (disposed) return
        controlAction(if (isPlaying) "pause" else "play")
    }

    fun stopFromNotification() {
        if (disposed) return
        isPlaying = false
        controlAction("stop")
        abandonFocus()
        mediaSession.isActive = false
        onStateChanged(currentStateMap())
    }

    fun currentStateMap(): Map<String, Any?> {
        return mapOf(
            "isPlaying" to isPlaying,
            "isMuted" to isMuted,
            "isFullscreen" to isFullscreen,
            "isInPip" to isInPip,
            "hasAudio" to hasAudio,
            "hasVideo" to hasVideo,
            "title" to title,
            "artist" to artist,
            "artworkUrl" to artworkUrl,
        )
    }

    private fun syncSessionAndService() {
        val hasMedia = hasAudio || hasVideo
        val stateCode = when {
            isPlaying && hasMedia -> PlaybackState.STATE_PLAYING
            hasMedia -> PlaybackState.STATE_PAUSED
            else -> PlaybackState.STATE_STOPPED
        }

        val playbackState = PlaybackState.Builder()
            .setActions(
                PlaybackState.ACTION_PLAY or
                    PlaybackState.ACTION_PAUSE or
                    PlaybackState.ACTION_PLAY_PAUSE or
                    PlaybackState.ACTION_STOP,
            )
            .setState(stateCode, PlaybackState.PLAYBACK_POSITION_UNKNOWN, if (isPlaying) 1.0f else 0.0f)
            .build()
        mediaSession.setPlaybackState(playbackState)

        val metadata = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title ?: "Rogue Browser")
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist ?: "Web Media")
            .apply {
                artworkUrl?.let { putString(MediaMetadata.METADATA_KEY_ALBUM_ART_URI, it) }
            }
            .build()
        mediaSession.setMetadata(metadata)

        if (isPlaying && hasMedia) {
            mediaSession.isActive = true
            requestFocus()
            MediaPlaybackService.startOrUpdate(
                context = appContext,
                coordinator = this,
                token = mediaSession.sessionToken,
                title = title,
                artist = artist,
                isPlaying = true,
            )
        } else if (hasMedia) {
            abandonFocus()
            MediaPlaybackService.startOrUpdate(
                context = appContext,
                coordinator = this,
                token = mediaSession.sessionToken,
                title = title,
                artist = artist,
                isPlaying = false,
            )
        } else {
            mediaSession.isActive = false
            abandonFocus()
            MediaPlaybackService.stopIfOwner(appContext, this)
        }
    }

    private fun requestFocus() {
        val manager = audioManager ?: return
        if (audioFocusRequest == null) {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                .build()
            audioFocusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(attrs)
                .setOnAudioFocusChangeListener(audioFocusListener)
                .build()
        }
        audioFocusRequest?.let { manager.requestAudioFocus(it) }
    }

    private fun abandonFocus() {
        val manager = audioManager ?: return
        audioFocusRequest?.let { manager.abandonAudioFocusRequest(it) }
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        mediaSession.isActive = false
        abandonFocus()
        MediaPlaybackService.stopIfOwner(appContext, this)
        mediaSession.release()
    }
}
