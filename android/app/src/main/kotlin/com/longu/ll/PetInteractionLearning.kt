package com.longu.ll

/** Three bounded scores; no interaction log, clock, or data beyond explicit pet actions. */
internal class PetInteractionLearning private constructor(
    val enabled: Boolean,
    val petScore: Int,
    val playScore: Int,
    val feedScore: Int,
) {
    val hasLearned: Boolean get() = petScore + playScore + feedScore > 0

    val preferredAction: String
        get() = when {
            leads(petScore, playScore, feedScore) -> "pet"
            leads(playScore, petScore, feedScore) -> "play"
            leads(feedScore, petScore, playScore) -> "feed"
            else -> ""
        }

    val playAffinity: Int
        get() = when (preferredAction) {
            "play" -> MAX_PLAY_AFFINITY
            "pet", "feed" -> -MAX_PLAY_AFFINITY
            else -> 0
        }

    fun withEnabled(value: Boolean): PetInteractionLearning = when {
        !value -> DISABLED
        enabled -> this
        else -> EMPTY
    }

    fun reset(): PetInteractionLearning = if (enabled) EMPTY else DISABLED

    fun record(action: String): PetInteractionLearning {
        if (!enabled || (action != "pet" && action != "play" && action != "feed")) return this
        val pet = decay(petScore) + if (action == "pet") SCORE_PER_ACTION else 0
        val play = decay(playScore) + if (action == "play") SCORE_PER_ACTION else 0
        val feed = decay(feedScore) + if (action == "feed") SCORE_PER_ACTION else 0
        return if (pet == petScore && play == playScore && feed == feedScore) this
            else PetInteractionLearning(true, pet, play, feed)
    }

    fun state(): Map<String, Any> = mapOf(
        "enabled" to enabled,
        "hasLearned" to hasLearned,
        "preferredAction" to preferredAction,
    )

    private fun leads(first: Int, second: Int, third: Int): Boolean =
        first >= MIN_WINNING_SCORE && first - maxOf(second, third) >= MIN_WINNING_MARGIN

    private fun decay(score: Int): Int = score * (DECAY_DIVISOR - 1) / DECAY_DIVISOR

    companion object {
        const val MAX_PLAY_AFFINITY = 1
        private const val SCORE_PER_ACTION = 8
        private const val DECAY_DIVISOR = 8
        // Every event decays all scores before adding its evidence; the sum never exceeds this.
        const val MAX_TOTAL_SCORE = SCORE_PER_ACTION * DECAY_DIVISOR
        private const val MIN_WINNING_SCORE = 28
        private const val MIN_WINNING_MARGIN = 12
        private val DISABLED = PetInteractionLearning(false, 0, 0, 0)
        private val EMPTY = PetInteractionLearning(true, 0, 0, 0)

        fun restore(enabled: Boolean, pet: Int = 0, play: Int = 0, feed: Int = 0): PetInteractionLearning {
            if (!enabled) return DISABLED
            if (pet !in 0..MAX_TOTAL_SCORE || play !in 0..MAX_TOTAL_SCORE || feed !in 0..MAX_TOTAL_SCORE ||
                pet + play + feed !in 1..MAX_TOTAL_SCORE) return EMPTY
            return PetInteractionLearning(true, pet, play, feed)
        }
    }
}
