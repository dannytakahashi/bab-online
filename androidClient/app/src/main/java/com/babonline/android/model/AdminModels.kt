package com.babonline.android.model

data class AdminPlayerRow(
    val id: String,
    val username: String,
    val isAdmin: Boolean = false,
    val isOnline: Boolean = false,
    val mergedInto: String? = null,
    val renamed: Boolean = false,
    val renameUnfinished: String? = null,
    val heldUntil: String? = null,
    val createdAt: String? = null,
    val lastSeenAt: String? = null,
    val gamesPlayed: Int = 0,
    val botGamesPlayed: Int = 0,
) {
    val isTombstone: Boolean get() = mergedInto != null
    val isHeldName: Boolean get() = isTombstone && heldUntil != null
}

data class AdminReportRow(
    val id: String,
    val reporter: String,
    val reported: String,
    val reporterDeleted: Boolean = false,
    val reportedDeleted: Boolean = false,
    val reason: String,
    val context: String? = null,
    val status: String = "open", // open, resolved, dismissed
    val createdAt: String? = null,
    val resolvedBy: String? = null,
    val resolutionNote: String? = null,
)

data class AdminAuditRow(
    val id: String,
    val action: String,
    val result: String, // ok, failed, forbidden
    val actor: String,
    val target: String? = null,
    val detail: String? = null,
    val at: String? = null,
)

data class AdminMergePlan(
    val target: String,
    val sources: List<String>,
    val planHash: String,
    val summaryLines: List<String> = emptyList(),
    val errors: List<String> = emptyList(),
    val warnings: List<String> = emptyList(),
    val retire: List<String> = emptyList(),
    val changeCount: Int = 0,
)

data class AdminResetLink(
    val username: String,
    val url: String,
    val expiresAt: String? = null,
)
