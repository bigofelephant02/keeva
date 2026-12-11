package tech.taicheng.keelune

import java.util.UUID

internal class SaveGrantStore {
    private val lock = Any()
    private val grants = HashMap<String, String>()

    fun register(uriString: String): String {
        if (uriString.isBlank()) {
            throw FileOpException("invalidReference")
        }
        synchronized(lock) {
            val grant = UUID.randomUUID().toString()
            grants[grant] = uriString
            return grant
        }
    }

    fun take(grant: String): String {
        synchronized(lock) {
            return grants.remove(grant) ?: throw FileOpException("notFound")
        }
    }

    fun discard(grant: String): String? {
        synchronized(lock) {
            return grants.remove(grant)
        }
    }
}
