package com.babonline.android.model

import com.babonline.android.network.SocketParsers
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LeaderboardRatingTest {

    @Test
    fun parseLeaderboardResponseReadsNullableRatingFieldsAndNullsPopulation() {
        val payload = JSONObject(
            """
            {
              "success": true,
              "leaderboard": [
                {
                  "username": "ava",
                  "profilePic": 2,
                  "gamesPlayed": 45,
                  "winRate": 62.2,
                  "pointsPerGame": 355.0,
                  "bidsPerGame": 34.0,
                  "tricksPerBid": 1.03,
                  "setRate": 11.5,
                  "drag": 13.0,
                  "faultsPerGame": 0.1,
                  "avgHSI": 102.4,
                  "rating": 1464,
                  "ratingError": 41,
                  "ratingGames": 45
                },
                {
                  "username": "ben",
                  "profilePic": 3,
                  "gamesPlayed": 22,
                  "winRate": 54.5,
                  "ratingGames": 22
                },
                {
                  "username": "cora",
                  "profilePic": 4,
                  "gamesPlayed": 5,
                  "winRate": 40.0
                },
                {
                  "username": "Population",
                  "isPopulation": true,
                  "gamesPlayed": 100,
                  "winRate": 50.0,
                  "rating": 1500,
                  "ratingError": 10,
                  "ratingGames": 100
                }
              ]
            }
            """.trimIndent(),
        )

        val rows = SocketParsers.parseLeaderboardResponse(payload)!!
        assertEquals(4, rows.size)

        // All three keys present
        val ava = rows[0]
        assertEquals(1464, ava.rating)
        assertEquals(41, ava.ratingError)
        assertEquals(45, ava.ratingGames)

        // Only ratingGames present -> rating & ratingError stay null (never 0)
        val ben = rows[1]
        assertNull(ben.rating)
        assertNull(ben.ratingError)
        assertEquals(22, ben.ratingGames)

        // None of the three keys present -> all null (never 0)
        val cora = rows[2]
        assertNull(cora.rating)
        assertNull(cora.ratingError)
        assertNull(cora.ratingGames)

        // Population row -> always null even if wire sent values
        val pop = rows[3]
        assertEquals(true, pop.isPopulation)
        assertNull(pop.rating)
        assertNull(pop.ratingError)
        assertNull(pop.ratingGames)
    }

    @Test
    fun ratingColumnPositionFormatAndSpokenCoverAllCases() {
        val entries = LeaderboardColumn.entries
        assertEquals(LeaderboardColumn.WIN_RATE.ordinal + 1, LeaderboardColumn.RATING.ordinal)
        assertEquals("rating", LeaderboardColumn.RATING.key)
        assertEquals("Rating", LeaderboardColumn.RATING.title)
        assertEquals(false, LeaderboardColumn.RATING.defaultAscending)
        assertEquals(30, LeaderboardColumn.RATED_GAMES)
        assertEquals(
            "Rating compares your bids and plays with Mary's, our strongest bot (1500). A first rating takes 30 games.",
            LeaderboardColumn.RATING_NOTE,
        )

        val ratedWithError = LeaderboardRow(username = "ava", rating = 1464, ratingError = 41, ratingGames = 45)
        assertEquals("1464 ±41", LeaderboardColumn.RATING.format(ratedWithError))
        assertEquals("Rating 1464, plus or minus 41", LeaderboardColumn.RATING.spoken(ratedWithError))

        val ratedNoError = LeaderboardRow(username = "dev", rating = 1520, ratingError = null, ratingGames = 60)
        assertEquals("1520", LeaderboardColumn.RATING.format(ratedNoError))
        assertEquals("Rating 1520", LeaderboardColumn.RATING.spoken(ratedNoError))

        val waiting = LeaderboardRow(username = "ben", rating = null, ratingError = null, ratingGames = 22)
        assertEquals("8 to go", LeaderboardColumn.RATING.format(waiting))
        assertEquals("8 more games until a first rating", LeaderboardColumn.RATING.spoken(waiting))
        val next = LeaderboardRow(username = "fay", ratingGames = 29)
        assertEquals("1 to go", LeaderboardColumn.RATING.format(next))
        assertEquals("1 more game until a first rating", LeaderboardColumn.RATING.spoken(next))

        val zeroGames = LeaderboardRow(username = "eli", rating = null, ratingError = null, ratingGames = 0)
        assertEquals("—", LeaderboardColumn.RATING.format(zeroGames))
        assertEquals("No rating", LeaderboardColumn.RATING.spoken(zeroGames))

        val none = LeaderboardRow(username = "cora")
        assertEquals("—", LeaderboardColumn.RATING.format(none))
        assertEquals("No rating", LeaderboardColumn.RATING.spoken(none))

        val pop = LeaderboardRow(username = "Population", isPopulation = true)
        assertEquals("—", LeaderboardColumn.RATING.format(pop))
        assertEquals("No rating", LeaderboardColumn.RATING.spoken(pop))
    }

    @Test
    fun sortAndRankByRatingOrdersRatedFirstInBothDirectionsAndPreservesTiesAndUnrankedPopulation() {
        val rows = listOf(
            LeaderboardRow(username = "pop", isPopulation = true, winRate = 50.0),
            LeaderboardRow(username = "unrated_none", ratingGames = null),
            LeaderboardRow(username = "unrated_5", ratingGames = 5),
            LeaderboardRow(username = "rated_low", rating = 1380, ratingError = 50, ratingGames = 35),
            LeaderboardRow(username = "rated_tie_a", rating = 1490, ratingError = 38, ratingGames = 42),
            LeaderboardRow(username = "unrated_22", ratingGames = 22),
            LeaderboardRow(username = "rated_tie_b", rating = 1490, ratingError = 44, ratingGames = 31),
            LeaderboardRow(username = "rated_high", rating = 1540, ratingError = 29, ratingGames = 80),
            LeaderboardRow(username = "unrated_zero", ratingGames = 0),
        )

        // Descending: rated high -> low (ties keep server order), then unrated by ratingGames high -> low (null = -1 keeps server order with pop)
        val desc = LeaderboardRow.sortAndRank(rows, LeaderboardColumn.RATING, ascending = false)
        assertEquals(
            listOf(
                1 to "rated_high",
                2 to "rated_tie_a",
                3 to "rated_tie_b",
                4 to "rated_low",
                5 to "unrated_22",
                6 to "unrated_5",
                7 to "unrated_zero",
                null to "pop",
                8 to "unrated_none",
            ),
            desc.map { it.first to it.second.username },
        )

        // Ascending: rated STILL first, low -> high (ties keep server order), then unrated STILL highest ratingGames first!
        val asc = LeaderboardRow.sortAndRank(rows, LeaderboardColumn.RATING, ascending = true)
        assertEquals(
            listOf(
                1 to "rated_low",
                2 to "rated_tie_a",
                3 to "rated_tie_b",
                4 to "rated_high",
                5 to "unrated_22",
                6 to "unrated_5",
                7 to "unrated_zero",
                null to "pop",
                8 to "unrated_none",
            ),
            asc.map { it.first to it.second.username },
        )
    }
}
