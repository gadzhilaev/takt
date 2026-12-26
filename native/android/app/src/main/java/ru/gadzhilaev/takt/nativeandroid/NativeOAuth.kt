package ru.gadzhilaev.takt.nativeandroid

import java.net.URI
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject

internal enum class OAuthProvider(val key: String, val label: String, val host: String) {
    VK("vk", "VK ID", "id.vk.ru"),
    Yandex("yandex", "Яндекс ID", "oauth.yandex.ru")
}

internal data class LoginMethods(
    val password: Boolean = true,
    val providers: List<OAuthProvider> = emptyList()
) {
    companion object {
        fun parse(source: JSONObject): LoginMethods {
            val flags = source.optJSONObject("providers")
            val available = OAuthProvider.entries.filter {
                source.optBoolean("native_oauth") && flags?.optJSONObject(it.key)?.optBoolean("enabled") == true
            }
            return LoginMethods(source.optBoolean("email_password", true), available)
        }
    }
}

// This is intentionally not Parcelable, Serializable or a data class. Browser redirects
// must match the in-memory start. The verifier belongs only in the POST request body.
internal class OAuthAttempt(
    val provider: OAuthProvider,
    private val state: String,
    private val verifier: String,
    private val redirect: String,
    val launch: HttpUrl,
    private val started: Long = System.nanoTime()
) {
    fun completion(callback: String, now: Long = System.nanoTime()): JSONObject {
        if (now - started !in 0 until TimeUnit.MINUTES.toNanos(10)) {
            throw ApiFailure(400, "Время входа истекло. Начните заново.")
        }
        fun invalid(): Nothing = throw ApiFailure(400, "Не удалось подтвердить вход. Начните заново.")
        if (callback.length > 16384) invalid()
        val uri = runCatching { URI(callback) }.getOrNull() ?: invalid()
        if (uri.scheme != "taktnative" || uri.rawAuthority != "oauth" ||
            uri.rawPath != "/callback" || uri.rawFragment != null || uri.rawQuery == null) invalid()
        val params = HttpUrl.Builder().scheme("https").host("localhost").encodedQuery(uri.rawQuery).build()
        fun single(name: String): String? {
            val values = params.queryParameterValues(name)
            if (values.size > 1) invalid()
            return values.singleOrNull()
        }
        if (single("state") != state) invalid()
        if ("error" in params.queryParameterNames || "oauth_error" in params.queryParameterNames) {
            throw ApiFailure(400, "Вход отменён или не подтверждён. Попробуйте ещё раз.")
        }
        val code = single("code")?.takeIf { it.isNotBlank() } ?: invalid()
        return JSONObject().put("provider", provider.key).put("state", state)
            .put("app_verifier", verifier).put("redirect_uri", redirect).put("code", code)
            .apply { single("device_id")?.takeIf { it.isNotBlank() }?.let { put("device_id", it) } }
    }

    companion object {
        fun parse(base: String, provider: OAuthProvider, data: JSONObject): OAuthAttempt {
            val auth = data.getString("authorize_url").toHttpUrl()
            val state = data.getString("state")
            val proof = data.getString("app_verifier")
            val redirect = data.getString("redirect_uri")
            require(auth.isHttps && auth.host == provider.host && auth.port == 443 &&
                auth.username.isEmpty() && auth.password.isEmpty() && auth.fragment == null)
            require(auth.queryParameterValues("state") == listOf(state) && state.isNotBlank())
            require(auth.queryParameterValues("redirect_uri") == listOf(redirect))
            require(proof.isNotBlank() && !auth.toString().contains(proof))
            val launch = base.toHttpUrl().newBuilder()
                .addPathSegments("api/v1/auth/oauth/launch")
                .addQueryParameter("url", auth.toString()).build()
            return OAuthAttempt(provider, state, proof, redirect, launch)
        }
    }
}
