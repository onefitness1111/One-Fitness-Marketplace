package com.fitnessworkout.onefitness

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.RgbAdjustment
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.Transformer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import kotlin.math.max
import kotlin.math.min

/** Media3 Transformer writes a 1080x1920 H.264 MP4 with the story PNG on top. */
@OptIn(UnstableApi::class)
object StoryVideoExporter {
    private const val channelName = "com.onefitness/story_video"

    fun register(messenger: BinaryMessenger, context: Context) {
        MethodChannel(messenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "export" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.error("bad_args", "Missing export arguments.", null)
                        return@setMethodCallHandler
                    }
                    export(context.applicationContext, args, result)
                }
                "frames" -> {
                    val args = call.arguments as? Map<*, *>
                    val path = args?.get("videoPath") as? String
                    val count = (args?.get("count") as? Number)?.toInt() ?: 8
                    if (path.isNullOrEmpty()) {
                        result.error("bad_args", "Missing video path.", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        val frames = thumbnails(path, count)
                        Handler(Looper.getMainLooper()).post { result.success(frames) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun export(context: Context, args: Map<*, *>, result: MethodChannel.Result) {
        val videoPath = args["videoPath"] as? String ?: ""
        val overlayPath = args["overlayPath"] as? String ?: ""
        val outputPath = args["outputPath"] as? String ?: ""
        val startMs = (args["startMs"] as? Number)?.toLong() ?: 0L
        val durationMs = (args["durationMs"] as? Number)?.toLong() ?: 5000L
        val brightness = (args["brightness"] as? Number)?.toFloat() ?: 1f
        val mute = args["mute"] as? Boolean ?: false
        val boomerang = args["boomerang"] as? Boolean ?: false
        val scale = (args["scale"] as? Number)?.toFloat() ?: 1f
        val translateX = (args["translateX"] as? Number)?.toFloat() ?: 0f
        val translateY = (args["translateY"] as? Number)?.toFloat() ?: 0f
        if (videoPath.isEmpty() || outputPath.isEmpty()) {
            result.error("bad_args", "Missing a video path.", null)
            return
        }
        val output = File(outputPath)
        if (output.exists()) output.delete()
        val overlay = BitmapFactory.decodeFile(overlayPath)
        try {
            if (boomerang) {
                val indexes = (args["frameIndexes"] as? List<*>)?.mapNotNull { (it as? Number)?.toInt() }.orEmpty()
                exportBoomerang(context, videoPath, overlay, output, durationMs, brightness, mute, scale, translateX, translateY, indexes, result)
            } else {
                exportClip(context, videoPath, overlay, output, startMs, startMs + durationMs, brightness, mute, scale, translateX, translateY, result)
            }
        } catch (error: Exception) {
            result.error("export", error.message, null)
        }
    }

    private fun exportClip(
        context: Context,
        videoPath: String,
        overlay: Bitmap?,
        output: File,
        startMs: Long,
        endMs: Long,
        brightness: Float,
        mute: Boolean,
        scale: Float,
        translateX: Float,
        translateY: Float,
        result: MethodChannel.Result,
    ) {
        val mediaItem = MediaItem.Builder()
            .setUri(Uri.fromFile(File(videoPath)))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(startMs)
                    .setEndPositionMs(endMs)
                    .build(),
            )
            .build()
        val edited = EditedMediaItem.Builder(mediaItem)
            .setRemoveAudio(mute)
            .setEffects(storyEffects(overlay, brightness, scale, translateX, translateY))
            .build()
        runTransformer(context, Composition.Builder(EditedMediaItemSequence.Builder(edited).build()).build(), output, result)
    }

    private fun exportBoomerang(
        context: Context,
        videoPath: String,
        overlay: Bitmap?,
        output: File,
        durationMs: Long,
        brightness: Float,
        mute: Boolean,
        scale: Float,
        translateX: Float,
        translateY: Float,
        indexes: List<Int>,
        result: MethodChannel.Result,
    ) {
        val order = if (indexes.isEmpty()) listOf(0) else indexes
        val frames = extractFrames(videoPath, (order.maxOrNull() ?: 0) + 1)
        if (frames.isEmpty()) {
            result.error("export", "Couldn't read the boomerang.", null)
            return
        }
        val frameMs = max(1L, durationMs / order.size)
        val dir = File(context.cacheDir, "story-boomerang").apply { mkdirs() }
        val items = ArrayList<EditedMediaItem>()
        order.forEachIndexed { position, index ->
            val source = frames[min(max(index, 0), frames.lastIndex)]
            val painted = paintFrame(source, overlay, brightness, scale, translateX, translateY)
            val file = File(dir, "f-$position.jpg")
            FileOutputStream(file).use { out -> painted.compress(Bitmap.CompressFormat.JPEG, 90, out) }
            if (painted != source) painted.recycle()
            val item = MediaItem.Builder()
                .setUri(Uri.fromFile(file))
                .setImageDurationMs(frameMs)
                .build()
            items.add(EditedMediaItem.Builder(item).setFrameRate(30).setRemoveAudio(true).build())
        }
        frames.forEach { if (!it.isRecycled) it.recycle() }
        val video = EditedMediaItemSequence.Builder(items).build()
        val composition = if (!mute) {
            val audioItem = EditedMediaItem.Builder(
                MediaItem.Builder()
                    .setUri(Uri.fromFile(File(videoPath)))
                    .setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder()
                            .setEndPositionMs(min(durationMs, 1500L))
                            .build(),
                    )
                    .build(),
            ).setRemoveVideo(true).build()
            val audio = EditedMediaItemSequence.Builder(setOf(androidx.media3.common.C.TRACK_TYPE_AUDIO))
                .addItem(audioItem)
                .setIsLooping(true)
                .build()
            Composition.Builder(video, audio).build()
        } else {
            Composition.Builder(video).build()
        }
        runTransformer(context, composition, output, result)
    }

    private fun storyEffects(overlay: Bitmap?, brightness: Float, scale: Float, dx: Float, dy: Float): Effects {
        val video = ArrayList<Effect>()
        video.add(Presentation.createForWidthAndHeight(1080, 1920, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP))
        val gain = max(0f, brightness)
        video.add(RgbAdjustment.Builder().setRedScale(gain).setGreenScale(gain).setBlueScale(gain).build())
        video.add(StoryPlacement(max(scale, 1f), dx, dy))
        if (overlay != null) {
            video.add(OverlayEffect(listOf(BitmapOverlay.createStaticBitmapOverlay(overlay))))
        }
        return Effects(emptyList(), video)
    }

    private fun runTransformer(context: Context, composition: Composition, output: File, result: MethodChannel.Result) {
        var finished = false
        val transformer = Transformer.Builder(context)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: androidx.media3.transformer.ExportResult) {
                    if (finished) return
                    finished = true
                    result.success(output.absolutePath)
                }

                override fun onError(
                    composition: Composition,
                    exportResult: androidx.media3.transformer.ExportResult,
                    exportException: androidx.media3.transformer.ExportException,
                ) {
                    if (finished) return
                    finished = true
                    result.error("export", exportException.message, null)
                }
            })
            .build()
        transformer.start(composition, output.absolutePath)
    }

    private fun extractFrames(path: String, count: Int): List<Bitmap> {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val durationUs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.times(1000) ?: 1_000_000L
            val samples = max(count, 1)
            (0 until samples).mapNotNull { index ->
                val time = durationUs * index / max(samples - 1, 1)
                retriever.getFrameAtTime(time, MediaMetadataRetriever.OPTION_CLOSEST)
            }
        } catch (_: Exception) {
            emptyList()
        } finally {
            retriever.release()
        }
    }

    private fun paintFrame(source: Bitmap, overlay: Bitmap?, brightness: Float, scale: Float, dx: Float, dy: Float): Bitmap {
        val out = Bitmap.createBitmap(1080, 1920, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(android.graphics.Color.BLACK)
        val fitted = max(1080f / source.width, 1920f / source.height) * max(scale, 1f)
        val matrix = Matrix()
        matrix.postScale(fitted, fitted)
        matrix.postTranslate((1080 - source.width * fitted) / 2f + dx, (1920 - source.height * fitted) / 2f + dy)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val gain = max(brightness, 0f)
        paint.colorFilter = ColorMatrixColorFilter(ColorMatrix(floatArrayOf(
            gain, 0f, 0f, 0f, 0f,
            0f, gain, 0f, 0f, 0f,
            0f, 0f, gain, 0f, 0f,
            0f, 0f, 0f, 1f, 0f,
        )))
        canvas.drawBitmap(source, matrix, paint)
        if (overlay != null) canvas.drawBitmap(overlay, null, android.graphics.Rect(0, 0, 1080, 1920), null)
        return out
    }

    private fun thumbnails(path: String, count: Int): List<ByteArray> {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val durationUs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.times(1000) ?: 1_000_000L
            val samples = max(count, 1)
            (0 until samples).mapNotNull { index ->
                val time = durationUs * index / samples
                val frame = retriever.getFrameAtTime(time, MediaMetadataRetriever.OPTION_CLOSEST) ?: return@mapNotNull null
                val stream = java.io.ByteArrayOutputStream()
                frame.compress(Bitmap.CompressFormat.JPEG, 70, stream)
                frame.recycle()
                stream.toByteArray()
            }
        } catch (_: Exception) {
            emptyList()
        } finally {
            retriever.release()
        }
    }
}

@OptIn(UnstableApi::class)
private class StoryPlacement(
    private val scale: Float,
    private val translateX: Float,
    private val translateY: Float,
) : androidx.media3.effect.MatrixTransformation {
    override fun getMatrix(presentationTimeUs: Long): Matrix {
        val matrix = Matrix()
        matrix.postScale(scale, scale)
        matrix.postTranslate(translateX / 540f, -translateY / 960f)
        return matrix
    }
}
