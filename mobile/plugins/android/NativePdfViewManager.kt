package me.naborajs.nsclouddrive

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.view.Gravity
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.ScrollView
import android.widget.TextView
import com.facebook.react.uimanager.SimpleViewManager
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.annotations.ReactProp
import java.io.File

class NativePdfViewManager : SimpleViewManager<FrameLayout>() {
  override fun getName(): String = "NsNativePdfView"

  override fun createViewInstance(reactContext: ThemedReactContext): FrameLayout {
    val container = FrameLayout(reactContext).apply {
      setBackgroundColor(Color.parseColor("#111827"))
    }
    val scroll = ScrollView(reactContext)
    val img = ImageView(reactContext).apply {
      adjustViewBounds = true
      scaleType = ImageView.ScaleType.FIT_CENTER
      setBackgroundColor(Color.WHITE)
    }
    scroll.addView(img)
    container.addView(scroll)
    container.tag = img
    return container
  }

  private fun showError(container: FrameLayout, msg: String) {
    container.removeAllViews()
    val tv = TextView(container.context).apply {
      text = msg
      setTextColor(Color.parseColor("#F87171"))
      gravity = Gravity.CENTER
      setPadding(32, 32, 32, 32)
    }
    container.addView(tv)
  }

  private fun closePdf(container: FrameLayout) {
    try {
      (container.getTag(R.id.nscd_pdf_renderer_tag) as? PdfRenderer)?.close()
    } catch (_: Throwable) {}
    try {
      (container.getTag(R.id.nscd_pdf_fd_tag) as? ParcelFileDescriptor)?.close()
    } catch (_: Throwable) {}
    container.setTag(R.id.nscd_pdf_renderer_tag, null)
    container.setTag(R.id.nscd_pdf_fd_tag, null)
  }

  private fun renderCurrentPage(container: FrameLayout) {
    val img = container.tag as? ImageView ?: return
    val uriStr = container.getTag(R.id.nscd_pdf_uri_tag) as? String ?: return
    val pageIdx = (container.getTag(R.id.nscd_pdf_page_tag) as? Int) ?: 0
    try {
      var renderer = container.getTag(R.id.nscd_pdf_renderer_tag) as? PdfRenderer
      val loadedUri = container.getTag(R.id.nscd_pdf_loaded_uri_tag) as? String
      if (renderer == null || loadedUri != uriStr) {
        closePdf(container)
        val pfd = if (uriStr.startsWith("content://")) {
          container.context.contentResolver.openFileDescriptor(Uri.parse(uriStr), "r")
        } else {
          val path = Uri.parse(uriStr).path ?: uriStr.removePrefix("file://")
          ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY)
        } ?: return showError(container, "Could not open PDF file.")
        renderer = PdfRenderer(pfd)
        container.setTag(R.id.nscd_pdf_fd_tag, pfd)
        container.setTag(R.id.nscd_pdf_renderer_tag, renderer)
        container.setTag(R.id.nscd_pdf_loaded_uri_tag, uriStr)
      }
      if (renderer.pageCount <= 0) {
        showError(container, "PDF contains no pages.")
        return
      }
      val safeIdx = pageIdx.coerceIn(0, renderer.pageCount - 1)
      val page = renderer.openPage(safeIdx)
      val targetW = (container.resources.displayMetrics.widthPixels - 24).coerceAtLeast(600)
      val targetH = ((targetW.toFloat() / page.width.coerceAtLeast(1)) * page.height.coerceAtLeast(1)).toInt()
        .coerceIn(200, 3200)
      val bmp = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
      bmp.eraseColor(Color.WHITE)
      page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
      page.close()
      img.setImageBitmap(bmp)
    } catch (t: Throwable) {
      showError(container, "Unable to render PDF (${t.message ?: "error"}). Tap Open App for external viewer.")
    }
  }

  @ReactProp(name = "sourceUri")
  fun setSourceUri(container: FrameLayout, uriStr: String?) {
    if (uriStr.isNullOrBlank()) return
    container.setTag(R.id.nscd_pdf_uri_tag, uriStr)
    renderCurrentPage(container)
  }

  @ReactProp(name = "pageIndex", defaultInt = 0)
  fun setPageIndex(container: FrameLayout, pageIndex: Int) {
    container.setTag(R.id.nscd_pdf_page_tag, pageIndex)
    renderCurrentPage(container)
  }

  override fun onDropViewInstance(view: FrameLayout) {
    closePdf(view)
    super.onDropViewInstance(view)
  }
}
