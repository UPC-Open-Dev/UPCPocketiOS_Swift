package com.upcpocket.shared.directory

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CampusDirectoryTest {
    private val raw = """{"offices":[{"id":"a","unit":"教务处","aliases":["教务"],"name":"学籍科","campus":"tdw","address":"办公楼","phones":[{"number":"0532-86981600"}],"sources":["https://jwc.upc.edu.cn/list.htm"]},{"id":"b","unit":"学院","name":"办公室","campus":"gzk","phones":[{"number":"86981601"}],"sources":["https://upol.upc.edu.cn/"]}]}"""
    @Test fun filtersByCampusAndAllTerms() {
        val directory = CampusDirectory.parse(raw)!!
        assertEquals(listOf("a"), directory.search("tdw", "教务 81600").map { it.id })
        assertEquals(emptyList(), directory.search("gzk", "学籍"))
        assertEquals(1, directory.search("gzk", "").size)
        assertEquals(emptyList(), directory.search("unknown", ""))
    }
    @Test fun rejectsInvalidAndUnsafeData() {
        assertNull(CampusDirectory.parse("not json"))
        assertNull(CampusDirectory.parse(raw.replace("https://jwc.upc.edu.cn/list.htm", "http://jwc.upc.edu.cn/")))
        assertNull(CampusDirectory.parse(raw.replace("0532-86981600", "13800000000")))
    }
}
