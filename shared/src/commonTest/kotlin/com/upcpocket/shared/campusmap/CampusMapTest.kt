package com.upcpocket.shared.campusmap

import com.upcpocket.shared.PocketError
import kotlin.test.*

class CampusMapTest {
    private val campus = """{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[{"id":"p","name":"图书馆","kind":"building","aliases":["图书"],"point":[0.001,0.001],"confidence":"osm"}],"network":{"nodes":[{"id":"a","point":[0.001,0.001]},{"id":"b","point":[0.0011,0.001]},{"id":"c","point":[0.0012,0.001]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"b","to":"c","walk":true,"bike":false}]}}"""
    private fun map() = CampusMap.parse("""{"version":1,"campuses":[${campus.replace("%s", "tdw")},${campus.replace("%s", "gzk")}]}""").value!!
    @Test fun searchAndInvalidData() {
        assertEquals("图书馆", map().search("tdw", "图书").single().name)
        assertTrue(map().search("other", "图书").isEmpty())
        assertEquals(PocketError.PROTOCOL, CampusMap.parse("{}").error)
    }
    @Test fun directedRoadAndSingleBikeHandoff() {
        val map = map(); val a = MapPoint(0.001, 0.001); val c = MapPoint(0.0012, 0.001)
        val route = map.route("tdw", a, c, true).value!!
        assertEquals(1, route.walkFromIndex)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", c, a, false).error)
        assertEquals(PocketError.INVALID_INPUT, map.route("tdw", MapPoint(2.0, 2.0), a, false).error)
    }

    @Test fun crossingRoadsWithoutSharedNodeStayDisconnected() {
        val graph = """{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[],"network":{"nodes":[{"id":"a","point":[0.001,0.002]},{"id":"b","point":[0.003,0.002]},{"id":"c","point":[0.002,0.001]},{"id":"d","point":[0.002,0.003]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"c","to":"d","walk":true,"bike":false}]}}"""
        val map = CampusMap.parse("""{"version":1,"campuses":[${graph.replace("%s", "tdw")},${graph.replace("%s", "gzk")}]}""").value!!
        val start = MapPoint(0.0015, 0.002)
        val end = MapPoint(0.002, 0.0028)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", start, end, true).error)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", start, end, false).error)
    }

    @Test fun midEdgeProjectionPreservesDirection() {
        val map = map()
        val earlier = MapPoint(0.00102, 0.001)
        val later = MapPoint(0.00108, 0.001)
        assertNotNull(map.route("tdw", earlier, later, false).value)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", later, earlier, false).error)
    }

    @Test fun snapOnJunctionCanChooseAnotherOutgoingRoad() {
        val fork = campus.replace("[0.0012,0.001]", "[0.001,0.0012]")
            .replace("\"from\":\"b\",\"to\":\"c\"", "\"from\":\"a\",\"to\":\"c\"")
        val map = CampusMap.parse("""{"version":1,"campuses":[${fork.replace("%s", "tdw")},${fork.replace("%s", "gzk")}]}""").value!!
        val junction = MapPoint(0.001, 0.001)
        val destination = MapPoint(0.001, 0.0012)
        val route = assertNotNull(map.route("tdw", junction, destination, false).value)
        assertEquals(listOf(junction, destination), route.points)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", destination, junction, false).error)
    }

    @Test fun choosesReachableSurveyedEntranceAndRejectsUntrustedPlace() {
        val graph = """{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[{"id":"building","name":"教学楼","kind":"building","aliases":[],"point":[0.002,0.002],"confidence":"osm"},{"id":"untrusted","name":"待核地点","kind":"building","aliases":[],"point":[0.001,0.001],"confidence":"estimated"},{"id":"near","name":"断路入口","kind":"entrance","aliases":[],"point":[0.001,0.002],"accessPoint":[0.001,0.002],"parentId":"building","confidence":"surveyed"},{"id":"far","name":"可达入口","kind":"entrance","aliases":[],"point":[0.002,0.001],"accessPoint":[0.002,0.001],"parentId":"building","confidence":"surveyed"}],"network":{"nodes":[{"id":"a","point":[0.001,0.001]},{"id":"b","point":[0.002,0.001]},{"id":"c","point":[0.001,0.002]},{"id":"d","point":[0.002,0.002]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"c","to":"d","walk":true,"bike":true}]}}"""
        val map = CampusMap.parse("""{"version":1,"campuses":[${graph.replace("%s", "tdw")},${graph.replace("%s", "gzk")}]}""").value!!
        val result = map.routePlaces("tdw", null, MapPoint(0.001, 0.001), "building", false).value!!
        assertEquals("可达入口", result.destinationEntrance)
        assertEquals(PocketError.CACHE_MISSING, map.routePlaces("tdw", null, MapPoint(0.001, 0.001), "untrusted", false).error)
    }
}
