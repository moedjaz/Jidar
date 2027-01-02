use rusqlite::params;

use crate::crypto::random_hex;
use crate::db::{meta_aad, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::vault::Session;

const MAX_TITLE_CHARS: usize = 200;
const MAX_NOTE_CHARS: usize = 5000;
const ITEM_TYPES: [&str; 5] = ["file", "note", "document", "secret", "link"];

/// A personal reminder saved in a collection, encrypted at rest like notes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Reminder {
    pub id: String,
    pub collection_id: String,
    pub title: String,
    pub note: String,
    pub remind_at: i64,
    pub item_type: String,
    pub item_id: String,
    pub done: bool,
    pub created_at: i64,
    pub updated_at: i64,
}

impl Session {
    fn reminder_aad(&self, column: &str, reminder_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "reminders", column, reminder_id)
    }

    fn validate_reminder_fields(
        &self,
        collection_id: &str,
        title: &str,
        note: &str,
        remind_at: i64,
        item_type: &str,
        item_id: &str,
    ) -> Result<(String, String, String, String)> {
        let title = title.trim();
        if title.is_empty() {
            return Err(JidarError::Storage("reminder title is required".into()));
        }
        if title.chars().count() > MAX_TITLE_CHARS {
            return Err(JidarError::Storage(format!(
                "reminder title is too long (max {MAX_TITLE_CHARS} characters)"
            )));
        }
        let note = note.trim();
        if note.chars().count() > MAX_NOTE_CHARS {
            return Err(JidarError::Storage(format!(
                "reminder note is too long (max {MAX_NOTE_CHARS} characters)"
            )));
        }
        if remind_at <= 0 {
            return Err(JidarError::Storage("reminder time is required".into()));
        }
        let item_type = item_type.trim();
        let item_id = item_id.trim();
        if item_type.is_empty() {
            if !item_id.is_empty() {
                return Err(JidarError::Storage(
                    "reminder link needs an item type".into(),
                ));
            }
        } else {
            if !ITEM_TYPES.contains(&item_type) {
                return Err(JidarError::Storage(
                    "reminder link item type is not supported".into(),
                ));
            }
            if item_id.is_empty() {
                return Err(JidarError::Storage(
                    "reminder link item is missing".into(),
                ));
            }
            let owner = self.item_collection(item_type, item_id)?;
            if owner != collection_id {
                return Err(JidarError::Storage(
                    "reminder link item is not in this collection".into(),
                ));
            }
        }
        Ok((
            title.to_string(),
            note.to_string(),
            item_type.to_string(),
            item_id.to_string(),
        ))
    }

    fn reminder_row(&self, reminder_id: &str) -> Result<Reminder> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT id, collection_id, title, note, remind_at, item_type, item_id, done, created_at, updated_at
                 FROM reminders WHERE id = ?1",
                params![reminder_id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, Vec<u8>>(2)?,
                        r.get::<_, Vec<u8>>(3)?,
                        r.get::<_, i64>(4)?,
                        r.get::<_, String>(5)?,
                        r.get::<_, String>(6)?,
                        r.get::<_, i64>(7)?,
                        r.get::<_, i64>(8)?,
                        r.get::<_, i64>(9)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("reminder {reminder_id}")))?;
        let (
            id,
            collection_id,
            title_blob,
            note_blob,
            remind_at,
            item_type,
            item_id,
            done,
            created_at,
            updated_at,
        ) = row;
        let title = open_text(&meta_key, &self.reminder_aad("title", &id), &title_blob)?;
        let note = open_text(&meta_key, &self.reminder_aad("note", &id), &note_blob)?;
        Ok(Reminder {
            id,
            collection_id,
            title,
            note,
            remind_at,
            item_type,
            item_id,
            done: done != 0,
            created_at,
            updated_at,
        })
    }

    pub fn create_reminder(
        &self,
        collection_id: &str,
        title: &str,
        note: &str,
        remind_at: i64,
        item_type: &str,
        item_id: &str,
    ) -> Result<Reminder> {
        let _ = self.unlock_collection_key(collection_id)?;
        let (title, note, item_type, item_id) =
            self.validate_reminder_fields(collection_id, title, note, remind_at, item_type, item_id)?;
        let meta_key = self.master()?.meta_key();
        let id = random_hex(16);
        let title_blob = seal_text(&meta_key, &self.reminder_aad("title", &id), &title)?;
        let note_blob = seal_text(&meta_key, &self.reminder_aad("note", &id), &note)?;
        let now = now_unix() as i64;
        self.conn()?
            .execute(
                "INSERT INTO reminders
                 (id, collection_id, title, note, remind_at, item_type, item_id, done, created_at, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 0, ?8, ?8)",
                params![
                    id,
                    collection_id,
                    title_blob,
                    note_blob,
                    remind_at,
                    item_type,
                    item_id,
                    now
                ],
            )
            .map_err(|e| JidarError::Storage(format!("cannot create reminder: {e}")))?;
        Ok(Reminder {
            id,
            collection_id: collection_id.to_string(),
            title,
            note,
            remind_at,
            item_type,
            item_id,
            done: false,
            created_at: now,
            updated_at: now,
        })
    }

    pub fn get_reminder(&self, reminder_id: &str) -> Result<Reminder> {
        self.reminder_row(reminder_id)
    }

    pub fn list_reminders(&self, collection_id: &str) -> Result<Vec<Reminder>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare(
                "SELECT id, title, note, remind_at, item_type, item_id, done, created_at, updated_at
                 FROM reminders WHERE collection_id = ?1
                 ORDER BY done ASC, remind_at ASC, created_at ASC",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, Vec<u8>>(2)?,
                    r.get::<_, i64>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, String>(5)?,
                    r.get::<_, i64>(6)?,
                    r.get::<_, i64>(7)?,
                    r.get::<_, i64>(8)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, title_blob, note_blob, remind_at, item_type, item_id, done, created_at, updated_at) =
                row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(&meta_key, &self.reminder_aad("title", &id), &title_blob)?;
            let note = open_text(&meta_key, &self.reminder_aad("note", &id), &note_blob)?;
            out.push(Reminder {
                id,
                collection_id: collection_id.to_string(),
                title,
                note,
                remind_at,
                item_type,
                item_id,
                done: done != 0,
                created_at,
                updated_at,
            });
        }
        Ok(out)
    }

    pub fn update_reminder(
        &self,
        reminder_id: &str,
        title: &str,
        note: &str,
        remind_at: i64,
        item_type: &str,
        item_id: &str,
        done: bool,
    ) -> Result<Reminder> {
        let existing = self.reminder_row(reminder_id)?;
        let (title, note, item_type, item_id) = self.validate_reminder_fields(
            &existing.collection_id,
            title,
            note,
            remind_at,
            item_type,
            item_id,
        )?;
        let meta_key = self.master()?.meta_key();
        let title_blob = seal_text(&meta_key, &self.reminder_aad("title", reminder_id), &title)?;
        let note_blob = seal_text(&meta_key, &self.reminder_aad("note", reminder_id), &note)?;
        let now = now_unix() as i64;
        let changed = self
            .conn()?
            .execute(
                "UPDATE reminders
                 SET title = ?2, note = ?3, remind_at = ?4, item_type = ?5, item_id = ?6, done = ?7, updated_at = ?8
                 WHERE id = ?1",
                params![
                    reminder_id,
                    title_blob,
                    note_blob,
                    remind_at,
                    item_type,
                    item_id,
                    if done { 1 } else { 0 },
                    now
                ],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("reminder {reminder_id}")));
        }
        self.reminder_row(reminder_id)
    }

    pub fn set_reminder_done(&self, reminder_id: &str, done: bool) -> Result<Reminder> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE reminders SET done = ?2, updated_at = ?3 WHERE id = ?1",
                params![reminder_id, if done { 1 } else { 0 }, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("reminder {reminder_id}")));
        }
        self.reminder_row(reminder_id)
    }

    pub fn delete_reminder(&self, reminder_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute("DELETE FROM reminders WHERE id = ?1", params![reminder_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("reminder {reminder_id}")));
        }
        Ok(())
    }
}
