package com.upcpocket.shared.directory

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
data class DirectoryPhone(val number: String, val label: String = "")

@Serializable
data class DirectoryOffice(
    val id: String, val unit: String, val aliases: List<String> = emptyList(),
    val name: String, val campus: String, val address: String = "",
    val phones: List<DirectoryPhone>, val sources: List<String>, val checkedOn: String = "",
)

@Serializable
private data class DirectoryCatalog(val offices: List<DirectoryOffice>)

class CampusDirectory private constructor(private val offices: List<DirectoryOffice>) {
    fun search(campus: String, keyword: String): List<DirectoryOffice> {
        if (campus != "tdw" && campus != "gzk") return emptyList()
        val terms = keyword.trim().lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
        return offices.filter { office ->
            office.campus == campus && terms.all { term ->
                (listOf(office.unit, office.name, office.address) + office.aliases +
                    office.phones.flatMap { listOf(it.number, it.label) }).any { it.lowercase().contains(term) }
            }
        }
    }

    companion object {
        fun parse(raw: String): CampusDirectory? = try {
            val offices = Json.decodeFromString<DirectoryCatalog>(raw).offices
            require(offices.isNotEmpty() && offices.map { it.id }.distinct().size == offices.size)
            require(offices.all { office ->
                office.id.isNotBlank() && office.unit.isNotBlank() && office.name.isNotBlank() &&
                    office.campus in listOf("tdw", "gzk") && office.phones.isNotEmpty() &&
                    office.phones.all { it.number.matches(Regex("(?:0532[- ]?)?8\\d{7}")) } &&
                    office.sources.isNotEmpty() && office.sources.all {
                        it.matches(Regex("https://[a-zA-Z0-9-]+(?:\\.[a-zA-Z0-9-]+)*\\.upc\\.edu\\.cn(?:/[^\\s]*)?"))
                    }
            })
            CampusDirectory(offices)
        } catch (_: IllegalArgumentException) { null }
    }
}
