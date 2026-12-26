package ru.gadzhilaev.takt.nativeandroid

internal data class TokenPair(val access: String, val refresh: String) {
    init { require(access.isNotBlank() && refresh.isNotBlank()) }
    override fun toString() = "TokenPair(redacted)"
}

internal interface TokenStore {
    fun read(): TokenPair?
    fun save(pair: TokenPair)
    fun clear()
}

internal data class SessionStamp(val generation: Long, val pair: TokenPair)

/** Refresh rotates credentials within a sign-in. Logout or another login invalidates every old call. */
internal class SessionVersion(private val store: TokenStore) {
    private var generation = 0L

    @Synchronized fun replace(pair: TokenPair?): Long {
        generation++
        if (pair == null) store.clear() else store.save(pair)
        return generation
    }

    @Synchronized fun snapshot(): SessionStamp? =
        store.read()?.let { SessionStamp(generation, it) }

    @Synchronized fun current(stamp: SessionStamp): SessionStamp {
        if (stamp.generation != generation) throw SessionChanged()
        return snapshot() ?: throw SessionChanged()
    }

    @Synchronized fun rotate(stamp: SessionStamp, next: TokenPair): SessionStamp {
        val existing = current(stamp)
        if (existing != stamp) return existing
        store.save(next)
        return SessionStamp(generation, next)
    }

    @Synchronized fun forget(stamp: SessionStamp) {
        if (snapshot() == stamp) replace(null)
    }
}

internal class SessionChanged : Exception("Выполнен вход в другой аккаунт")
