package ru.gadzhilaev.takt.nativeandroid.feature.projects.data

import ru.gadzhilaev.takt.nativeandroid.Member

internal fun normalizedProjectName(value: String): String? {
    val name = value.trim()
    val count = name.codePointCount(0, name.length)
    return name.takeIf { count in 1..200 }
}

internal fun memberInitials(name: String): String {
    val words = name.trim().split(Regex("\\s+")).filter(String::isNotEmpty)
    fun first(word: String) = String(Character.toChars(word.codePointAt(0)))
    return when {
        words.isEmpty() -> "?"
        words.size == 1 -> first(words[0])
        else -> first(words.first()) + first(words.last())
    }.uppercase()
}

internal fun projectMemberSummary(members: List<Member>): List<Pair<String, String>> =
    members.map { member -> memberInitials(member.name) to member.role }
