package com.upcpocket.shared.directory

import java.io.File
import kotlin.test.Test
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class BundledDirectoryTest {
    @Test fun bundledDirectoryIsValidAndContainsBothCampuses() {
        val file = sequenceOf(File("../iosApp/Sources/DirectoryData.json"), File("iosApp/Sources/DirectoryData.json"))
            .first { it.isFile }
        val directory = assertNotNull(CampusDirectory.parse(file.readText(Charsets.UTF_8)))
        assertTrue(directory.search("tdw", "").isNotEmpty())
        assertTrue(directory.search("gzk", "").isNotEmpty())
    }
}
