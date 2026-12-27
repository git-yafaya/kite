package com.yafaya.kite.system

import android.app.Activity
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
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

    @Test fun lostRequestTellsUserWhichActionToRepeat() {
        assertEquals("导出未完成，请重新导出", interruptedMessage(0x4b42, Activity.RESULT_OK))
        assertEquals("恢复未完成，请重新选择备份", interruptedMessage(0x4b43, Activity.RESULT_OK))
        for (request in listOf(0x4b42, 0x4b43)) {
            assertNull(interruptedMessage(request, Activity.RESULT_CANCELED))
            assertTrue(BackupChannel().onActivityResult(request, Activity.RESULT_CANCELED, null))
        }
        assertFalse(BackupChannel().onActivityResult(0x4b49, Activity.RESULT_OK, null))
    }
}
