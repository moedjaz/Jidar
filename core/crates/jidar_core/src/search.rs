use rusqlite::params;

use crate::db::{meta_aad, open_opt_text, open_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::vault::Session;

/// One search result across notes and files in a collection.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SearchHit {
    pub item_type: String,
    pub item_id: String,
    pub title: String,
}

fn fts_query(raw: &str) -> String {
    raw.split_whitespace()
        .filter(|t| !t.is_empty())
        .map(|t| format!("\"{}\"", t.replace('"', "\"\"")))
        .collect::<Vec<_>>()
        .join(" ")
}

impl Session {
    /// Basic full-text search across note titles/bodies and file names inside the
    /// encrypted database. Terms are ANDed.
    pub fn search(&self, collection_id: &str, query: &str) -> Result<Vec<SearchHit>> {
        let meta_key = self.master()?.meta_key();
        let match_expr = fts_query(query);
        if match_expr.is_empty() {
            return Ok(Vec::new());
        }
        let conn = self.conn()?;
        let mut hits = Vec::new();

        let mut note_stmt = conn
            .prepare(
                "SELECT n.id, n.title FROM fts_notes f JOIN notes n ON n.id = f.item_id
                 WHERE fts_notes MATCH ?1 AND f.collection_id = ?2 AND n.deleted_at IS NULL
                 ORDER BY n.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let note_rows = note_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in note_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "notes", "title", &id),
                &title_blob,
            )?;
            hits.push(SearchHit {
                item_type: "note".into(),
                item_id: id,
                title,
            });
        }

        let mut file_stmt = conn
            .prepare(
                "SELECT t.id, t.name FROM fts_files f JOIN files t ON t.id = f.item_id
                 WHERE fts_files MATCH ?1 AND f.collection_id = ?2 AND t.deleted_at IS NULL
                   AND NOT EXISTS (SELECT 1 FROM document_files df WHERE df.file_id = t.id)
                 ORDER BY t.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let file_rows = file_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in file_rows {
            let (id, name_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "files", "name", &id),
                &name_blob,
            )?;
            hits.push(SearchHit {
                item_type: "file".into(),
                item_id: id,
                title,
            });
        }

        let mut secret_stmt = conn
            .prepare(
                "SELECT s.id, s.title FROM fts_secrets f JOIN secrets s ON s.id = f.item_id
                 WHERE fts_secrets MATCH ?1 AND f.collection_id = ?2 AND s.deleted_at IS NULL
                 ORDER BY s.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let secret_rows = secret_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in secret_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "secrets", "title", &id),
                &title_blob,
            )?;
            hits.push(SearchHit {
                item_type: "secret".into(),
                item_id: id,
                title,
            });
        }

        let mut doc_stmt = conn
            .prepare(
                "SELECT d.id, d.title FROM fts_documents f JOIN documents d ON d.id = f.item_id
                 WHERE fts_documents MATCH ?1 AND f.collection_id = ?2 AND d.deleted_at IS NULL
                 ORDER BY d.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let doc_rows = doc_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in doc_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "documents", "title", &id),
                &title_blob,
            )?;
            hits.push(SearchHit {
                item_type: "document".into(),
                item_id: id,
                title,
            });
        }

        let mut link_stmt = conn
            .prepare(
                "SELECT l.id, l.title FROM fts_links f JOIN links l ON l.id = f.item_id
                 WHERE fts_links MATCH ?1 AND f.collection_id = ?2 AND l.deleted_at IS NULL
                 ORDER BY l.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let link_rows = link_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Option<Vec<u8>>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in link_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_opt_text(
                &meta_key,
                &meta_aad(self.vault_id(), "links", "title", &id),
                title_blob,
            )?
            .unwrap_or_default();
            hits.push(SearchHit {
                item_type: "link".into(),
                item_id: id,
                title,
            });
        }
        Ok(hits)
    }

    /// Marks an item as a favourite.
    pub fn add_favourite(&self, collection_id: &str, item_type: &str, item_id: &str) -> Result<()> {
        let owner = self.item_collection(item_type, item_id)?;
        if owner != collection_id {
            return Err(JidarError::Storage("item belongs to another collection".into()));
        }
        self.conn()?
            .execute(
                "INSERT OR REPLACE INTO favourites (item_type, item_id, collection_id, created_at) VALUES (?1, ?2, ?3, ?4)",
                params![item_type, item_id, collection_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    pub fn remove_favourite(&self, item_type: &str, item_id: &str) -> Result<()> {
        self.conn()?
            .execute(
                "DELETE FROM favourites WHERE item_type = ?1 AND item_id = ?2",
                params![item_type, item_id],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    /// Favourited items in a collection, as `(item_type, item_id)`.
    pub fn list_favourites(&self, collection_id: &str) -> Result<Vec<(String, String)>> {
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT item_type, item_id FROM favourites WHERE collection_id = ?1 ORDER BY created_at DESC")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
        }
        Ok(out)
    }

    fn collection_names(&self) -> Result<std::collections::HashMap<String, String>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT id, name FROM collections")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?)))
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = std::collections::HashMap::new();
        for row in rows {
            let (id, name_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let name = open_text(&meta_key, &meta_aad(self.vault_id(), "collections", "name", &id), &name_blob)?;
            out.insert(id, name);
        }
        Ok(out)
    }

    fn load_tag_index(&self) -> Result<std::collections::HashMap<(String, String), Vec<String>>> {
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT item_type, item_id, tag_id FROM item_tags")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out: std::collections::HashMap<(String, String), Vec<String>> = std::collections::HashMap::new();
        for row in rows {
            let (item_type, item_id, tag_id) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            out.entry((item_type, item_id)).or_default().push(tag_id);
        }
        Ok(out)
    }

    fn load_favourite_index(&self) -> Result<std::collections::HashSet<(String, String)>> {
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT item_type, item_id FROM favourites")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = std::collections::HashSet::new();
        for row in rows {
            out.insert(row.map_err(|e| JidarError::Storage(e.to_string()))?);
        }
        Ok(out)
    }

    #[allow(clippy::too_many_arguments)]
    fn collect_global(
        &self,
        item_type: &str,
        table: &str,
        title_col: &str,
        fts: &str,
        match_expr: &str,
        order_col: &str,
        limit: i64,
        names: &std::collections::HashMap<String, String>,
    ) -> Result<Vec<GlobalSearchHit>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let owned_clause = if table == "files" {
            " AND NOT EXISTS (SELECT 1 FROM document_files df WHERE df.file_id = t.id)"
        } else {
            ""
        };
        let (sql, params_vec): (String, Vec<Box<dyn rusqlite::ToSql>>) = if match_expr.is_empty() {
            (
                format!(
                    "SELECT t.id, t.collection_id, t.{title_col}, t.created_at, t.updated_at FROM {table} t
                     WHERE t.deleted_at IS NULL{owned_clause} ORDER BY t.{order_col} DESC LIMIT ?1"
                ),
                vec![Box::new(limit)],
            )
        } else {
            (
                format!(
                    "SELECT t.id, t.collection_id, t.{title_col}, t.created_at, t.updated_at FROM {fts} f
                     JOIN {table} t ON t.id = f.item_id
                     WHERE {fts} MATCH ?1 AND t.deleted_at IS NULL{owned_clause} ORDER BY t.{order_col} DESC LIMIT ?2"
                ),
                vec![Box::new(match_expr.to_string()), Box::new(limit)],
            )
        };
        let mut stmt = conn.prepare(&sql).map_err(|e| JidarError::Storage(e.to_string()))?;
        let refs: Vec<&dyn rusqlite::ToSql> = params_vec.iter().map(|p| p.as_ref()).collect();
        let rows = stmt
            .query_map(refs.as_slice(), |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Option<Vec<u8>>>(2)?,
                    r.get::<_, i64>(3)?,
                    r.get::<_, i64>(4)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, collection_id, title_blob, created_at, updated_at) =
                row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_opt_text(
                &meta_key,
                &meta_aad(self.vault_id(), table, title_col, &id),
                title_blob,
            )?
            .unwrap_or_default();
            let collection_name = names.get(&collection_id).cloned().unwrap_or_default();
            out.push(GlobalSearchHit {
                item_type: item_type.to_string(),
                item_id: id,
                title,
                collection_id,
                collection_name,
                created_at,
                updated_at,
            });
        }
        Ok(out)
    }

    /// Global search across every collection, with optional type, collection,
    /// tag, date and favourite filters. An empty query lists matching items
    /// ordered by most recently updated.
    pub fn search_global(&self, query: &str, filters: &SearchFilters) -> Result<Vec<GlobalSearchHit>> {
        let match_expr = fts_query(query);
        let names = self.collection_names()?;
        let tag_index = self.load_tag_index()?;
        let fav_index = self.load_favourite_index()?;
        let kinds: &[(&str, &str, &str, &str)] = &[
            ("note", "notes", "title", "fts_notes"),
            ("file", "files", "name", "fts_files"),
            ("secret", "secrets", "title", "fts_secrets"),
            ("document", "documents", "title", "fts_documents"),
            ("link", "links", "title", "fts_links"),
        ];
        let mut hits = Vec::new();
        for (item_type, table, title_col, fts) in kinds {
            if !filters.item_types.is_empty() && !filters.item_types.iter().any(|t| t == item_type) {
                continue;
            }
            let mut type_hits = self.collect_global(
                item_type,
                table,
                title_col,
                fts,
                &match_expr,
                "updated_at",
                300,
                &names,
            )?;
            type_hits.retain(|h| {
                if !filters.collection_ids.is_empty() && !filters.collection_ids.contains(&h.collection_id) {
                    return false;
                }
                if let Some(after) = filters.updated_after {
                    if h.updated_at < after {
                        return false;
                    }
                }
                if let Some(before) = filters.updated_before {
                    if h.updated_at > before {
                        return false;
                    }
                }
                let key = (h.item_type.clone(), h.item_id.clone());
                if filters.favourites_only && !fav_index.contains(&key) {
                    return false;
                }
                if !filters.tag_ids.is_empty() {
                    let tags = tag_index.get(&key);
                    let has_tag = tags
                        .map(|list| list.iter().any(|t| filters.tag_ids.contains(t)))
                        .unwrap_or(false);
                    if !has_tag {
                        return false;
                    }
                }
                true
            });
            hits.append(&mut type_hits);
        }
        hits.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
        hits.truncate(300);
        Ok(hits)
    }

    /// The newest items across every collection.
    pub fn recent_items(&self, limit: usize) -> Result<Vec<GlobalSearchHit>> {
        let names = self.collection_names()?;
        let kinds: &[(&str, &str, &str, &str)] = &[
            ("note", "notes", "title", "fts_notes"),
            ("file", "files", "name", "fts_files"),
            ("secret", "secrets", "title", "fts_secrets"),
            ("document", "documents", "title", "fts_documents"),
            ("link", "links", "title", "fts_links"),
        ];
        let mut hits = Vec::new();
        for (item_type, table, title_col, fts) in kinds {
            let mut type_hits = self.collect_global(
                item_type,
                table,
                title_col,
                fts,
                "",
                "created_at",
                limit as i64,
                &names,
            )?;
            hits.append(&mut type_hits);
        }
        hits.sort_by(|a, b| b.created_at.cmp(&a.created_at));
        hits.truncate(limit);
        Ok(hits)
    }
}

/// One hit from a global search or listing, with its collection's name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GlobalSearchHit {
    pub item_type: String,
    pub item_id: String,
    pub title: String,
    pub collection_id: String,
    pub collection_name: String,
    pub created_at: i64,
    pub updated_at: i64,
}

/// Filters applied on top of a search query. Empty lists mean "no restriction".
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SearchFilters {
    pub item_types: Vec<String>,
    pub collection_ids: Vec<String>,
    pub tag_ids: Vec<String>,
    pub updated_after: Option<i64>,
    pub updated_before: Option<i64>,
    pub favourites_only: bool,
}
