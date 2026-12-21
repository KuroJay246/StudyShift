package app.shiftstudy.mobile

internal data class ResolvedAreaName(
    val name: String,
    val label: String,
)

/** Reduces a reverse-geocoded address to broad place names, never street details. */
internal object ApproximateAreaName {
    fun fromComponents(
        locality: String?,
        subAdministrativeArea: String?,
        administrativeArea: String?,
        countryName: String?,
    ): ResolvedAreaName? {
        val normalizedLocality = locality.normalized()
        val normalizedSubAdministrative = subAdministrativeArea.normalized()
        val normalizedAdministrative = administrativeArea.normalized()
        val normalizedCountry = countryName.normalized()
        val name = normalizedLocality
            ?: normalizedSubAdministrative
            ?: normalizedAdministrative
            ?: normalizedCountry
            ?: return null

        val labelParts = listOfNotNull(
            normalizedLocality,
            normalizedSubAdministrative,
            normalizedAdministrative,
            normalizedCountry,
        ).distinctBy { it.lowercase() }
        return ResolvedAreaName(name = name, label = labelParts.joinToString(", "))
    }

    private fun String?.normalized(): String? = this
        ?.trim()
        ?.replace(Regex("\\s+"), " ")
        ?.takeIf(String::isNotEmpty)
}
