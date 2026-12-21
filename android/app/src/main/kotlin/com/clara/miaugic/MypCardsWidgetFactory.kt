package com.clara.miaugic

import android.content.Context
import android.net.Uri
import android.view.View
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream

class MypCardsWidgetFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val values = args as? Map<*, *>
        val id = (values?.get("id") as? String)?.takeIf { it.matches(Regex("[1-9][0-9]{0,9}")) }
        val theme = if (values?.get("dark") == true) "escuro" else "claro"
        val web = WebView(context)
        web.settings.apply {
            javaScriptEnabled = id != null
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            allowContentAccess = false
            allowFileAccess = false
            domStorageEnabled = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false)
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                request.isForMainFrame || !allowed(request.url)

            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse? {
                if (request.isForMainFrame && request.url.scheme == "data") return null
                if (allowed(request.url)) return null
                return WebResourceResponse(
                    "text/plain", "UTF-8", 403, "Forbidden", emptyMap(), ByteArrayInputStream(ByteArray(0)),
                )
            }

            private fun allowed(uri: Uri): Boolean =
                uri.scheme == "https" && uri.userInfo == null &&
                    (uri.port == -1 || uri.port == 443) &&
                    (uri.host == "mypcards.com" || uri.host == "img.mypcards.com")
        }
        val html = if (id == null) {
            "<!doctype html><p>Edição MYP inválida.</p>"
        } else {
            """
            <!doctype html><html lang="pt-BR"><meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <meta name="referrer" content="no-referrer">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src https://mypcards.com/js/embed.js; frame-src https://mypcards.com; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
            <style>
            .widget-help{font:14px sans-serif;padding:12px;color:CanvasText;background:Canvas}
            [data-myp-carta]:not(:empty) + .widget-help{display:none}
            </style><body style="margin:0;overflow:auto">
            <div data-myp-carta="$id" data-myp-layout="horizontal" data-myp-imagem="nao" data-myp-tema="$theme" data-myp-alinhamento="esquerda"></div><p class="widget-help">Se o widget não carregar, use o link da edição no MYP Cards.</p>
            <script src="https://mypcards.com/js/embed.js" async></script>
            </body></html>
            """.trimIndent()
        }
        web.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
        return object : PlatformView {
            override fun getView(): View = web
            override fun dispose() {
                web.stopLoading()
                web.destroy()
            }
        }
    }
}
