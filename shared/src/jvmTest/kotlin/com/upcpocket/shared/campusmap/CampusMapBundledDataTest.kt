package com.upcpocket.shared.campusmap

import com.upcpocket.shared.PocketError
import java.io.File
import kotlin.test.*

class CampusMapBundledDataTest {
    private fun map(): CampusMap {
        val raw = File("../iosApp/Sources/CampusMapResources/campus_map.json").readText()
        return assertNotNull(CampusMap.parse(raw).value)
    }

    @Test fun bundledDataParsesAndSearches() {
        val map = map()
        assertEquals(setOf("tdw", "gzk"), map.campuses.map { it.id }.toSet())
        assertTrue(map.search("tdw", "图书馆").isNotEmpty())
        assertTrue(map.campuses.all { it.network.nodes.isNotEmpty() && it.network.edges.isNotEmpty() })
    }

    @Test fun tangdaowanSouthGateToTennisHasWalkingTail() {
        val map = map()
        val walking = assertNotNull(map.routePlaces("tdw", "south-gate", null, "stadium-tennis", false).value)
        val cycling = assertNotNull(map.routePlaces("tdw", "south-gate", null, "stadium-tennis", true).value)
        assertTrue(walking.meters > 100)
        assertEquals(-1, walking.bikeFromIndex)
        assertTrue(cycling.walkFromIndex >= 0)
        assertTrue(cycling.walkFromIndex < cycling.points.lastIndex)
        assertNotNull(cycling.destinationEntrance)
    }

    @Test fun tangdaowanDormsReachCyclingNetworkViaExistingFootpaths() {
        val map = map()
        for (dorm in listOf("dorm-1", "dorm-12")) {
            val route = assertNotNull(map.routePlaces("tdw", dorm, null, "south-gate", true).value)
            assertTrue(route.bikeFromIndex > 0)
            assertTrue(route.bikeFromIndex < route.points.lastIndex)
        }
    }

    @Test fun sportsGroundCanBeEitherWalkingEndpoint() {
        val map = map()
        val sportsGround = map.search("tdw", "体育场").first { it.name == "体育场" }.id
        assertNotNull(map.routePlaces("tdw", "south-gate", null, sportsGround, false).value)
        assertNotNull(map.routePlaces("tdw", sportsGround, null, "south-gate", false).value)
    }

    @Test fun guzhenkouEastIsRoutableButWestAndOutsideAreNotInvented() {
        val map = map()
        assertNotNull(map.routePlaces("gzk", "osm-n12977523915", null, "teach", false).value)
        assertEquals(PocketError.CACHE_MISSING, map.routePlaces("gzk", "osm-n12977523915", null, "west-dorm", false).error)
        assertEquals(PocketError.INVALID_INPUT, map.routePlaces("gzk", null, MapPoint(0.0, 0.0), "teach", false).error)
    }
}
