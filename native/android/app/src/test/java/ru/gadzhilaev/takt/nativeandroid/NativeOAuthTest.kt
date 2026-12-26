package ru.gadzhilaev.takt.nativeandroid

import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class NativeOAuthTest {
    private val redirect = "https://taktapp.ru/api/v1/auth/oauth/callback"
    private val start = JSONObject()
        .put("authorize_url", "https://id.vk.ru/authorize".toHttpUrl().newBuilder()
            .addQueryParameter("redirect_uri", redirect)
            .addQueryParameter("state", "attempt").build().toString())
        .put("state", "attempt").put("redirect_uri", redirect).put("app_verifier", "only-on-device")
    private val attempt get() = OAuthAttempt.parse("https://taktapp.ru", OAuthProvider.VK, start)

    @Test fun startKeepsTheAppVerifierOutOfTheBrowserAndLogs() {
        val request = attempt
        assertEquals("/api/v1/auth/oauth/launch", request.launch.encodedPath)
        assertEquals(start.getString("authorize_url"), request.launch.queryParameter("url"))
        assertFalse(request.launch.toString().contains("only-on-device"))
        assertFalse(request.toString().contains("only-on-device"))
        val callback = "taktnative://oauth/callback?code=one%2Btwo%3D&state=attempt&device_id=mobile"
        val body = request.completion(callback)
        assertEquals("one+two=", body.getString("code"))
        assertEquals("mobile", body.getString("device_id"))
        assertEquals("only-on-device", body.getString("app_verifier"))
        assertEquals(redirect, body.getString("redirect_uri"))
    }

    @Test fun unexpectedCallbacksDoNotCreateASession() {
        val request = attempt
        val valid = "taktnative://oauth/callback?state=attempt&code=x"
        for (invalid in listOf(
            valid.replace("taktnative:", "takt:"), valid.replace("oauth/", "other/"),
            valid.replace("oauth/", "user@oauth/"), valid.replace("callback", "callback/extra"),
            valid.replace("attempt", "another"), valid.replace("code=x", "code="),
            "$valid&state=other", "$valid&code=other", "$valid#error", "$valid&error=access_denied"
        )) {
            assertThrows(ApiFailure::class.java) { request.completion(invalid) }
        }
        assertThrows(ApiFailure::class.java) {
            request.completion(valid, System.nanoTime() + TimeUnit.MINUTES.toNanos(11))
        }
    }

    @Test fun loginButtonsFollowServerAvailability() {
        val flags = JSONObject("""{"providers":{"vk":{"enabled":true},"yandex":{"enabled":false}}}""")
        assertTrue(LoginMethods.parse(flags).providers.isEmpty())
        val methods = LoginMethods.parse(flags.put("native_oauth", true).put("email_password", false))
        assertEquals(listOf(OAuthProvider.VK), methods.providers)
        assertFalse(methods.password)
    }

    @Test fun onlyProviderAuthorizationURLsCanBeLaunched() {
        start.put("authorize_url", start.getString("authorize_url").replace("id.vk.ru", "example.com"))
        assertThrows(IllegalArgumentException::class.java) { attempt }
    }
}
