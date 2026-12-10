package io.github.sarahrogue81.rogue_browser.media

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.media.session.MediaSession
import android.os.IBinder
import io.github.sarahrogue81.rogue_browser.R

class MediaPlaybackService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PLAY_PAUSE -> {
                activeCoordinator?.togglePlayPause()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                activeCoordinator?.stopFromNotification()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
        }

        val token = currentToken
        if (token == null) {
            stopSelf()
            return START_NOT_STICKY
        }

        val notification = buildNotification(
            token = token,
            title = currentTitle ?: "Rogue Browser",
            artist = currentArtist ?: if (currentIsPlaying) "Playing media" else "Paused",
            isPlaying = currentIsPlaying,
        )
        startForeground(
            NOTIFICATION_ID,
            notification,
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
        )
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        super.onDestroy()
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    private fun ensureNotificationChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Media Playback",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Background audio and video playback controls"
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(
        token: MediaSession.Token,
        title: String,
        artist: String,
        isPlaying: Boolean,
    ): Notification {
        val playPauseIntent = PendingIntent.getService(
            this,
            101,
            Intent(this, MediaPlaybackService::class.java).setAction(ACTION_PLAY_PAUSE),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = PendingIntent.getService(
            this,
            102,
            Intent(this, MediaPlaybackService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentIntent = if (launchIntent != null) {
            PendingIntent.getActivity(
                this,
                100,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        } else {
            null
        }

        val playPauseIcon = Icon.createWithResource(
            this,
            if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
        )
        val playPauseLabel = if (isPlaying) "Pause" else "Play"
        val stopIcon = Icon.createWithResource(
            this,
            android.R.drawable.ic_menu_close_clear_cancel,
        )

        val builder = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(artist)
            .setSmallIcon(R.drawable.ic_launcher_globe)
            .setOngoing(isPlaying)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(
                Notification.Action.Builder(playPauseIcon, playPauseLabel, playPauseIntent).build(),
            )
            .addAction(
                Notification.Action.Builder(stopIcon, "Stop", stopIntent).build(),
            )
            .setStyle(
                Notification.MediaStyle()
                    .setMediaSession(token)
                    .setShowActionsInCompactView(0, 1),
            )

        if (contentIntent != null) {
            builder.setContentIntent(contentIntent)
        }
        return builder.build()
    }

    companion object {
        const val CHANNEL_ID = "rogue_media_playback"
        const val NOTIFICATION_ID = 9001
        const val ACTION_PLAY_PAUSE = "io.github.sarahrogue81.rogue_browser.media.ACTION_PLAY_PAUSE"
        const val ACTION_STOP = "io.github.sarahrogue81.rogue_browser.media.ACTION_STOP"

        @Volatile
        private var currentToken: MediaSession.Token? = null

        @Volatile
        private var currentTitle: String? = null

        @Volatile
        private var currentArtist: String? = null

        @Volatile
        private var currentIsPlaying: Boolean = false

        @Volatile
        private var activeCoordinator: MediaSessionCoordinator? = null

        fun startOrUpdate(
            context: Context,
            coordinator: MediaSessionCoordinator,
            token: MediaSession.Token,
            title: String?,
            artist: String?,
            isPlaying: Boolean,
        ) {
            activeCoordinator = coordinator
            currentToken = token
            currentTitle = title?.takeIf { it.isNotBlank() }
            currentArtist = artist?.takeIf { it.isNotBlank() }
            currentIsPlaying = isPlaying
            try {
                val intent = Intent(context, MediaPlaybackService::class.java)
                context.startForegroundService(intent)
            } catch (_: Exception) {
                // Background foreground-service start restriction on Android; session stays active.
            }
        }

        fun stopIfOwner(context: Context, coordinator: MediaSessionCoordinator) {
            if (activeCoordinator === coordinator) {
                activeCoordinator = null
                currentToken = null
                currentTitle = null
                currentArtist = null
                currentIsPlaying = false
                try {
                    context.stopService(Intent(context, MediaPlaybackService::class.java))
                } catch (_: Exception) {
                    // Ignore if not running.
                }
            }
        }
    }
}
