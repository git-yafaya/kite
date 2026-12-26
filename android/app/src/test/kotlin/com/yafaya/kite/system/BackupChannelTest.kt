package com.yafaya.kite.system

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.ByteArrayInputStream

class BackupChannelTest {
    @Test fun preserveAllBytesAtLimit() {
        val source = ByteArray(MAX_BACKUP_BYTES) { it.toByte() }
        assertArrayEquals(source, readBackupBytes(ByteArrayInputStream(source)))
    }

    @Test fun oversizedStreamStopsBeforeReadingWholeFile() {
        val input = ByteArrayInputStream(ByteArray(MAX_BACKUP_BYTES + 2 * DEFAULT_BUFFER_SIZE))
        assertThrows(BackupTooLarge::class.java) { readBackupBytes(input) }
        assertEquals(DEFAULT_BUFFER_SIZE, input.available())
    }
}
