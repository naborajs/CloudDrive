package me.naborajs.nsclouddrive

import android.graphics.Color
import android.net.Uri
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.MediaController
import android.widget.VideoView
import com.facebook.react.bridge.ReadableMap
import com.facebook.react.uimanager.SimpleViewManager
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.annotations.ReactProp

class NativeVideoPlayerViewManager : SimpleViewManager<FrameLayout>() {
  override fun getName(): String = "NsNativeVideoView"

  override fun createViewInstance(reactContext: ThemedReactContext): FrameLayout {
    val container = FrameLayout(reactContext).apply {
      setBackgroundColor(Color.BLACK)
    }
    val videoView = VideoView(reactContext).apply {
      layoutParams = FrameLayout.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.MATCH_PARENT,
        Gravity.CENTER
      )
    }
    val controller = MediaController(reactContext)
    controller.setAnchorView(videoView)
    videoView.setMediaController(controller)
    videoView.setOnPreparedListener { mp ->
      mp.isLooping = false
      videoView.start()
      controller.show(2500)
    }
    videoView.setOnErrorListener { _, _, _ ->
      // Keep UI responsive; user can tap External Player fallback button in modal.
      true
    }
    container.addView(videoView)
    container.tag = videoView
    return container
  }

  private fun getVideoView(container: FrameLayout): VideoView? = container.tag as? VideoView

  @ReactProp(name = "sourceUri")
  fun setSourceUri(container: FrameLayout, uriStr: String?) {
    val vv = getVideoView(container) ?: return
    if (uriStr.isNullOrBlank()) {
      vv.stopPlayback()
      return
    }
    container.setTag(R.id.nscd_video_uri_tag, uriStr)
    reloadIfReady(container)
  }

  @ReactProp(name = "headers")
  fun setHeaders(container: FrameLayout, headers: ReadableMap?) {
    val map = HashMap<String, String>()
    if (headers != null) {
      val iter = headers.keySetIterator()
      while (iter.hasNextKey()) {
        val k = iter.nextKey()
        val v = headers.getString(k)
        if (!k.isNullOrBlank() && v != null) {
          map[k] = v
        }
      }
    }
    container.setTag(R.id.nscd_video_headers_tag, map)
    reloadIfReady(container)
  }

  @Suppress("UNCHECKED_CAST")
  private fun reloadIfReady(container: FrameLayout) {
    val vv = getVideoView(container) ?: return
    val uriStr = container.getTag(R.id.nscd_video_uri_tag) as? String ?: return
    val headers = container.getTag(R.id.nscd_video_headers_tag) as? Map<String, String>
    val lastApplied = container.getTag(R.id.nscd_video_applied_tag) as? String
    val headersDigest = java.util.Objects.hash(
      uriStr,
      headers?.entries?.sortedBy { it.key }?.joinToString("|") { "${it.key}=${it.value}" } ?: ""
    ).toString()
    if (headersDigest == lastApplied) return
    container.setTag(R.id.nscd_video_applied_tag, headersDigest)
    try {
      val uri = Uri.parse(uriStr)
      if (!headers.isNullOrEmpty()) {
        vv.setVideoURI(uri, headers)
      } else {
        vv.setVideoURI(uri)
      }
      vv.requestFocus()
    } catch (_: Throwable) {
      // ignore
    }
  }

  override fun onDropViewInstance(view: FrameLayout) {
    try {
      getVideoView(view)?.stopPlayback()
    } catch (_: Throwable) {
      // ignore
    }
    super.onDropViewInstance(view)
  }
}
