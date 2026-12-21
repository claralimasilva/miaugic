package com.clara.miaugic

import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Local ML Kit execution. Only preparation fetches model files; no rule text
 * is sent to a network service. */
internal class RulesTranslation {
    private var channel: MethodChannel? = null
    private val options = TranslatorOptions.Builder()
        .setSourceLanguage(TranslateLanguage.ENGLISH)
        .setTargetLanguage(TranslateLanguage.PORTUGUESE)
        .build()

    fun attach(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miaugic/rules_translation")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "prepare" -> {
                    try {
                        val translator = Translation.getClient(options)
                        try {
                            translator.downloadModelIfNeeded(DownloadConditions.Builder().requireWifi().build())
                                .addOnCompleteListener { task ->
                                    translator.close()
                                    if (task.isSuccessful) result.success(null)
                                    else result.error("model_unavailable", "Offline language preparation failed.", null)
                                }
                        } catch (e: RuntimeException) {
                            translator.close()
                            throw e
                        }
                    } catch (_: RuntimeException) {
                        result.error("model_unavailable", "Offline language preparation failed.", null)
                    }
                }
                "translate" -> {
                    val text = call.arguments as? String
                    if (text.isNullOrBlank() || text.length > 8000) {
                        result.error("invalid_argument", "Invalid rule text.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val translator = Translation.getClient(options)
                        try {
                            translator.translate(text).addOnCompleteListener { task ->
                                translator.close()
                                if (task.isSuccessful) result.success(task.result)
                                else result.error("translation_unavailable", "Offline translation failed.", null)
                            }
                        } catch (e: RuntimeException) {
                            translator.close()
                            throw e
                        }
                    } catch (_: RuntimeException) {
                        result.error("translation_unavailable", "Offline translation failed.", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
