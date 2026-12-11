use zeroize::Zeroizing;

use super::{
    GroupTreeBuilder, ImportFormat, ImportSourceHint, ImportedEntry, ImportedField, ParsedImport,
    TransferError,
};

const MAX_CSV_COLUMNS: usize = 256;

#[derive(Clone, Copy, PartialEq, Eq)]
enum ColumnRole {
    Title,
    Username,
    Password,
    Url,
    Notes,
    Totp,
    Group,
    Tags,
    BitwardenFields,
    Ignore,
    Custom(usize),
}

pub(super) fn parse(text: &str, file_name: Option<&str>) -> Result<ParsedImport, TransferError> {
    let text = text.strip_prefix('\u{FEFF}').unwrap_or(text);
    let mut scanner = CsvScanner::new(text);

    let header_cells = loop {
        let Some(row) = scanner.next_row()? else {
            return Err(TransferError::EmptySource);
        };
        if !row_is_blank(&row) {
            break row;
        }
    };

    if header_cells.len() > MAX_CSV_COLUMNS {
        return Err(TransferError::ResourceLimit);
    }

    let header_names: Vec<String> = header_cells
        .iter()
        .map(|cell| cell.trim().to_owned())
        .collect();
    let headers_lower: Vec<String> = header_names
        .iter()
        .map(|name| name.to_ascii_lowercase())
        .collect();

    let hint = detect_dialect(&headers_lower, file_name);
    let roles = assign_roles(&header_names, &headers_lower, hint)?;

    let mut tree = GroupTreeBuilder::new();
    let mut skipped_rows = 0usize;

    while let Some(row) = scanner.next_row()? {
        if row_is_blank(&row) {
            skipped_rows += 1;
            continue;
        }

        let mut entry = ImportedEntry::default();
        let mut group_path: Option<String> = None;

        for (idx, role) in roles.iter().enumerate() {
            let Some(raw) = row.get(idx) else {
                continue;
            };
            match *role {
                ColumnRole::Title => entry.title = raw.as_str().to_owned(),
                ColumnRole::Username => entry.username = raw.as_str().to_owned(),
                ColumnRole::Password => entry.password = raw.clone(),
                ColumnRole::Url => entry.url = raw.as_str().to_owned(),
                ColumnRole::Notes => entry.notes = raw.clone(),
                ColumnRole::Totp => {
                    let trimmed = raw.trim();
                    if !trimmed.is_empty() {
                        entry.totp = Some(Zeroizing::new(trimmed.to_owned()));
                    }
                }
                ColumnRole::Group => {
                    let trimmed = raw.trim();
                    if !trimmed.is_empty() {
                        group_path = Some(trimmed.to_owned());
                    }
                }
                ColumnRole::Tags => parse_tags(raw, &mut entry.tags),
                ColumnRole::BitwardenFields => parse_bitwarden_fields(raw, &mut entry.fields),
                ColumnRole::Ignore => {}
                ColumnRole::Custom(header_idx) => {
                    if !raw.is_empty() {
                        entry.fields.push(ImportedField {
                            name: header_names[header_idx].clone(),
                            value: raw.clone(),
                            protected: false,
                        });
                    }
                }
            }
        }

        tree.push(group_path.as_deref(), entry)?;
    }

    if tree.root_entries.is_empty() && tree.groups.is_empty() {
        return Err(TransferError::EmptySource);
    }

    Ok(ParsedImport {
        format: ImportFormat::Csv,
        hint,
        root_entries: tree.root_entries,
        groups: tree.groups,
        skipped_rows,
    })
}

fn row_is_blank(row: &[Zeroizing<String>]) -> bool {
    row.iter().all(|cell| cell.trim().is_empty())
}

fn has(headers: &[String], key: &str) -> bool {
    headers.iter().any(|h| h == key)
}

fn has_any(headers: &[String], keys: &[&str]) -> bool {
    keys.iter().any(|key| has(headers, key))
}

fn detect_dialect(headers: &[String], file_name: Option<&str>) -> ImportSourceHint {
    let file = file_name.map(str::to_ascii_lowercase).unwrap_or_default();
    let is_1p_file = file.contains("1password");
    let is_safari_file = file.contains("safari") || file.contains("apple");
    let is_firefox_file = file.contains("firefox");
    let is_chrome_file = file.contains("chrome") || file.contains("edge") || file.contains("brave");

    if has_any(
        headers,
        &[
            "login_username",
            "login_password",
            "login_uri",
            "login_totp",
        ],
    ) || (has(headers, "folder") && has(headers, "type") && has(headers, "name"))
    {
        return ImportSourceHint::Bitwarden;
    }

    if (has(headers, "group")
        && has_any(
            headers,
            &[
                "title", "username", "password", "url", "notes", "totp", "tags",
            ],
        ))
        || (has(headers, "totp") && has(headers, "tags"))
    {
        return ImportSourceHint::KeePassXc;
    }

    if (has(headers, "otpauth")
        && (has_any(headers, &["type", "archived", "favorite", "vault"]) || is_1p_file))
        || (has(headers, "type")
            && has(headers, "title")
            && has_any(headers, &["password", "url", "username", "notes"])
            && !has(headers, "folder")
            && !has(headers, "group"))
    {
        return ImportSourceHint::OnePassword;
    }

    if has(headers, "otpauth")
        || (is_safari_file && has(headers, "title") && has(headers, "password"))
    {
        return ImportSourceHint::Safari;
    }

    if has_any(headers, &["httprealm", "formactionorigin"])
        || (has(headers, "guid")
            && has_any(
                headers,
                &["timecreated", "timelastused", "timepasswordchanged"],
            ))
        || (has(headers, "url")
            && has(headers, "username")
            && has(headers, "password")
            && !has_any(headers, &["name", "title", "group", "folder"])
            && !is_chrome_file)
    {
        return ImportSourceHint::Firefox;
    }

    if (has(headers, "name")
        && has(headers, "url")
        && has(headers, "username")
        && has(headers, "password"))
        || (is_chrome_file && has(headers, "username") && has(headers, "password"))
    {
        return if is_firefox_file {
            ImportSourceHint::Firefox
        } else {
            ImportSourceHint::Chrome
        };
    }

    ImportSourceHint::Generic
}

fn assign_roles(
    header_names: &[String],
    headers_lower: &[String],
    hint: ImportSourceHint,
) -> Result<Vec<ColumnRole>, TransferError> {
    let mut roles = Vec::with_capacity(headers_lower.len());
    let mut used_title = false;
    let mut used_username = false;
    let mut used_password = false;
    let mut used_url = false;
    let mut used_notes = false;
    let mut used_totp = false;
    let mut used_group = false;
    let mut used_tags = false;
    let mut used_bw_fields = false;

    let has_exact_title = has(headers_lower, "title");
    let has_exact_name = has(headers_lower, "name");
    let has_primary_username = has_any(headers_lower, &["username", "user_name", "login_username"]);

    for (idx, lower) in headers_lower.iter().enumerate() {
        if header_names[idx].is_empty() {
            roles.push(ColumnRole::Ignore);
            continue;
        }
        let role = match lower.as_str() {
            "title" if !used_title => {
                used_title = true;
                ColumnRole::Title
            }
            "name" if !has_exact_title && !used_title => {
                used_title = true;
                ColumnRole::Title
            }
            "account" if !has_exact_title && !has_exact_name && !used_title => {
                used_title = true;
                ColumnRole::Title
            }
            "username" | "user_name" | "login_username" if !used_username => {
                used_username = true;
                ColumnRole::Username
            }
            "login" | "login name" | "email" | "user"
                if !has_primary_username && !used_username =>
            {
                used_username = true;
                ColumnRole::Username
            }
            "password" | "pass" | "login_password" if !used_password => {
                used_password = true;
                ColumnRole::Password
            }
            "url" | "uri" | "login_uri" | "website" | "web site" | "homepage" if !used_url => {
                used_url = true;
                ColumnRole::Url
            }
            "notes" | "note" | "comments" | "comment" | "memo" if !used_notes => {
                used_notes = true;
                ColumnRole::Notes
            }
            "totp" | "otp" | "otpauth" | "login_totp" if !used_totp => {
                used_totp = true;
                ColumnRole::Totp
            }
            "group" | "folder" if !used_group => {
                used_group = true;
                ColumnRole::Group
            }
            "tags" | "tag" if !used_tags => {
                used_tags = true;
                ColumnRole::Tags
            }
            "fields" if hint == ImportSourceHint::Bitwarden && !used_bw_fields => {
                used_bw_fields = true;
                ColumnRole::BitwardenFields
            }
            "favorite" | "type" | "reprompt" if hint == ImportSourceHint::Bitwarden => {
                ColumnRole::Ignore
            }
            "type" | "favorite" | "archived" if hint == ImportSourceHint::OnePassword => {
                ColumnRole::Ignore
            }
            "httprealm"
            | "formactionorigin"
            | "guid"
            | "timecreated"
            | "timelastused"
            | "timepasswordchanged"
                if hint == ImportSourceHint::Firefox =>
            {
                ColumnRole::Ignore
            }
            _ => ColumnRole::Custom(idx),
        };
        roles.push(role);
    }

    let core_count = usize::from(used_title)
        + usize::from(used_username)
        + usize::from(used_password)
        + usize::from(used_url)
        + usize::from(used_notes)
        + usize::from(used_totp);

    if !used_password && core_count < 2 {
        return Err(TransferError::UnrecognizedFormat);
    }

    Ok(roles)
}

fn parse_tags(raw: &str, out: &mut Vec<String>) {
    for part in raw
        .split([';', ',', '\t'])
        .map(str::trim)
        .filter(|segment| !segment.is_empty())
    {
        if !out.iter().any(|existing| existing == part) {
            out.push(part.to_owned());
        }
    }
}

fn parse_bitwarden_fields(raw: &str, out: &mut Vec<ImportedField>) {
    for line in raw.split('\n') {
        let line = line.strip_suffix('\r').unwrap_or(line);
        if line.trim().is_empty() {
            continue;
        }
        if let Some((name, value)) = line.split_once(':') {
            let name = name.trim();
            if name.is_empty() {
                continue;
            }
            let value = value.strip_prefix(' ').unwrap_or(value);
            out.push(ImportedField {
                name: name.to_owned(),
                value: Zeroizing::new(value.to_owned()),
                protected: false,
            });
        }
    }
}

struct CsvScanner<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl<'a> CsvScanner<'a> {
    fn new(text: &'a str) -> Self {
        Self {
            bytes: text.as_bytes(),
            pos: 0,
        }
    }

    fn next_row(&mut self) -> Result<Option<Vec<Zeroizing<String>>>, TransferError> {
        if self.pos >= self.bytes.len() {
            return Ok(None);
        }

        let mut row = Vec::new();
        loop {
            let cell = self.next_cell()?;
            row.push(cell);
            if self.pos >= self.bytes.len() {
                return Ok(Some(row));
            }
            match self.bytes[self.pos] {
                b',' => {
                    self.pos += 1;
                    if self.pos >= self.bytes.len() {
                        row.push(Zeroizing::new(String::new()));
                        return Ok(Some(row));
                    }
                }
                b'\r' => {
                    self.pos += 1;
                    if self.pos < self.bytes.len() && self.bytes[self.pos] == b'\n' {
                        self.pos += 1;
                    }
                    return Ok(Some(row));
                }
                b'\n' => {
                    self.pos += 1;
                    return Ok(Some(row));
                }
                _ => return Err(TransferError::Corrupted),
            }
        }
    }

    fn next_cell(&mut self) -> Result<Zeroizing<String>, TransferError> {
        if self.pos < self.bytes.len() && self.bytes[self.pos] == b'"' {
            self.pos += 1;
            let mut value = Zeroizing::new(Vec::new());
            let mut seg_start = self.pos;
            while self.pos < self.bytes.len() {
                if self.bytes[self.pos] == b'"' {
                    value.extend_from_slice(&self.bytes[seg_start..self.pos]);
                    self.pos += 1;
                    if self.pos < self.bytes.len() && self.bytes[self.pos] == b'"' {
                        value.push(b'"');
                        self.pos += 1;
                        seg_start = self.pos;
                        continue;
                    }
                    if self.pos < self.bytes.len()
                        && !matches!(self.bytes[self.pos], b',' | b'\r' | b'\n')
                    {
                        return Err(TransferError::Corrupted);
                    }
                    let text = String::from_utf8(std::mem::take(&mut *value))
                        .map_err(|_| TransferError::NotUtf8)?;
                    return Ok(Zeroizing::new(text));
                }
                self.pos += 1;
            }
            return Err(TransferError::Corrupted);
        }

        let start = self.pos;
        while self.pos < self.bytes.len() {
            match self.bytes[self.pos] {
                b',' | b'\r' | b'\n' => break,
                b'"' => return Err(TransferError::Corrupted),
                _ => self.pos += 1,
            }
        }
        let slice = std::str::from_utf8(&self.bytes[start..self.pos])
            .map_err(|_| TransferError::NotUtf8)?;
        Ok(Zeroizing::new(slice.to_owned()))
    }
}

#[cfg(test)]
mod tests {
    use super::super::*;

    #[test]
    fn rfc4180_handles_bom_crlf_cr_lf_multiline_quotes_and_rejects_unclosed() {
        let bom_crlf = "\u{FEFF}\"Title\",\"Username\",\"Password\",\"Notes\"\r\n\"Escaped \"\"Quote\"\"\",\"u1\",\"p1\",\"line1\r\nline2\"\r\n\r\n\"Second\",\"u2\",\"p2\",\"single\"\r";
        let parsed = parse_plaintext_import(bom_crlf.as_bytes(), None).unwrap();
        assert_eq!(parsed.format, ImportFormat::Csv);
        assert_eq!(parsed.skipped_rows, 1);
        assert_eq!(parsed.root_entries.len(), 2);
        assert_eq!(parsed.root_entries[0].title, "Escaped \"Quote\"");
        assert_eq!(parsed.root_entries[0].notes.as_str(), "line1\r\nline2");
        assert_eq!(parsed.root_entries[1].title, "Second");

        // CR-only line endings.
        let cr_only = "title,username,password\rAlpha,bob,pw1\rBeta,carol,pw2\r";
        let parsed_cr = parse_plaintext_import(cr_only.as_bytes(), None).unwrap();
        assert_eq!(parsed_cr.entry_count(), 2);

        // Unclosed quote -> Corrupted.
        let unclosed = "title,username,password\n\"unterminated,bob,pw";
        assert_eq!(
            parse_plaintext_import(unclosed.as_bytes(), None).err(),
            Some(TransferError::Corrupted)
        );

        // Trailing non-delimiter after closing quote -> Corrupted.
        let garbage_after_quote = "title,username,password\n\"quoted\"extra,bob,pw\n";
        assert_eq!(
            parse_plaintext_import(garbage_after_quote.as_bytes(), None).err(),
            Some(TransferError::Corrupted)
        );
    }

    #[test]
    fn csv_rejects_unrecognized_headers_and_empty_rows_only() {
        for bad in [
            "Date,Amount,Description\n2026-01-01,10.00,Coffee\n",
            "ID,Name,Price\n1,Widget,9.99\n",
            "foo,bar,baz\n1,2,3\n",
        ] {
            assert_eq!(
                parse_plaintext_import(bad.as_bytes(), None).err(),
                Some(TransferError::UnrecognizedFormat)
            );
        }

        let header_only = "Title,Username,Password\n\n  , , \n";
        assert_eq!(
            parse_plaintext_import(header_only.as_bytes(), None).err(),
            Some(TransferError::EmptySource)
        );
    }

    #[test]
    fn csv_detects_keepassxc_and_maps_groups_tags_totp_and_custom_columns() {
        let data = concat!(
            "\"Group\",\"Title\",\"Username\",\"Password\",\"URL\",\"Notes\",\"TOTP\",\"Tags\",\"PIN\"\r\n",
            "\"Work/Cloud\",\"Console\",\"ops\",\"pw-1\",\"https://cloud.invalid\",\"memo\",\"otpauth://totp/Cloud?secret=AAAA\",\"prod;critical\",\"4321\"\r\n",
            "\"Work/Dev\",\"Repo\",\"dev\",\"pw-2\",\"\",\"\",\"\",\"code\",\"\"\r\n",
            "\"\",\"RootEntry\",\"root\",\"pw-3\",\"\",\"\",\"\",\"\",\"9999\"\r\n",
        );
        let parsed = parse_plaintext_import(data.as_bytes(), None).unwrap();
        assert_eq!(parsed.format, ImportFormat::Csv);
        assert_eq!(parsed.hint, ImportSourceHint::KeePassXc);
        assert_eq!(parsed.entry_count(), 3);
        assert_eq!(parsed.group_count(), 3); // Work, Cloud, Dev
        assert_eq!(parsed.root_entries.len(), 1);
        assert_eq!(parsed.root_entries[0].title, "RootEntry");
        assert_eq!(parsed.root_entries[0].fields.len(), 1);
        assert_eq!(parsed.root_entries[0].fields[0].name, "PIN");
        assert_eq!(parsed.root_entries[0].fields[0].value.as_str(), "9999");
        assert!(!parsed.root_entries[0].fields[0].protected);

        let work = &parsed.groups[0];
        assert_eq!(work.name, "Work");
        assert_eq!(work.groups.len(), 2);
        let cloud = &work.groups[0];
        assert_eq!(cloud.name, "Cloud");
        assert_eq!(cloud.entries[0].tags, vec!["prod", "critical"]);
        assert_eq!(
            cloud.entries[0].totp.as_ref().map(|v| v.as_str()),
            Some("otpauth://totp/Cloud?secret=AAAA")
        );
        // Empty custom column "PIN" on Repo must not create an empty custom field.
        assert!(work.groups[1].entries[0].fields.is_empty());
    }

    #[test]
    fn csv_detects_bitwarden_and_parses_multiline_fields() {
        let data = concat!(
            "folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\n",
            "\"Finance/Bank\",1,login,\"Bank\",\"note\",\"PIN: 1234\nBranch: Main\",0,\"https://bank.invalid\",\"alice\",\"pw-bank\",\"JBSWY3DPEHPK3PXP\"\n",
            "\"\",0,note,\"Safe\",\"private note\",\"\",0,\"\",\"\",\"\",\"\"\n",
        );
        let parsed = parse_plaintext_import(data.as_bytes(), None).unwrap();
        assert_eq!(parsed.hint, ImportSourceHint::Bitwarden);
        assert_eq!(parsed.entry_count(), 2);
        assert_eq!(parsed.group_count(), 2);
        let bank = &parsed.groups[0].groups[0].entries[0];
        assert_eq!(bank.title, "Bank");
        assert_eq!(bank.username, "alice");
        assert_eq!(bank.password.as_str(), "pw-bank");
        assert_eq!(bank.url, "https://bank.invalid");
        assert_eq!(bank.notes.as_str(), "note");
        assert_eq!(
            bank.totp.as_ref().map(|z| z.as_str()),
            Some("JBSWY3DPEHPK3PXP")
        );
        assert_eq!(bank.fields.len(), 2);
        assert_eq!(bank.fields[0].name, "PIN");
        assert_eq!(bank.fields[0].value.as_str(), "1234");
        assert!(!bank.fields[0].protected);
        assert_eq!(bank.fields[1].name, "Branch");
        assert_eq!(bank.fields[1].value.as_str(), "Main");

        let safe = &parsed.root_entries[0];
        assert_eq!(safe.title, "Safe");
        assert_eq!(safe.notes.as_str(), "private note");
        assert!(safe.fields.is_empty());
    }

    #[test]
    fn csv_detects_safari_onepassword_chrome_firefox_and_generic_dialects() {
        let safari = "Title,URL,Username,Password,Notes,OTPAuth\nMail,https://mail.invalid,u,p,n,otpauth://totp/Mail?secret=AAAA\n";
        let p_safari = parse_plaintext_import(safari.as_bytes(), None).unwrap();
        assert_eq!(p_safari.hint, ImportSourceHint::Safari);
        assert_eq!(
            p_safari.root_entries[0].totp.as_ref().map(|v| v.as_str()),
            Some("otpauth://totp/Mail?secret=AAAA")
        );

        let onepass = "Title,Url,Username,Password,Notes,OTPAuth,Type,Tags\nPortal,https://1p.invalid,u,p,n,,Login,\"work,sso\"\n";
        let p_1p = parse_plaintext_import(onepass.as_bytes(), None).unwrap();
        assert_eq!(p_1p.hint, ImportSourceHint::OnePassword);
        assert_eq!(p_1p.root_entries[0].tags, vec!["work", "sso"]);
        assert!(p_1p.root_entries[0].fields.is_empty());

        let chrome = "name,url,username,password,note\nShop,https://shop.invalid,buyer,pw,fast\n";
        let p_chrome =
            parse_plaintext_import(chrome.as_bytes(), Some("edge-passwords.csv")).unwrap();
        assert_eq!(p_chrome.hint, ImportSourceHint::Chrome);
        assert_eq!(p_chrome.root_entries[0].notes.as_str(), "fast");

        let firefox = "url,username,password,httpRealm,formActionOrigin,guid,timeCreated,timeLastUsed,timePasswordChanged\nhttps://ff.invalid,fox,pw,,,,1,2,3\n";
        let p_ff = parse_plaintext_import(firefox.as_bytes(), None).unwrap();
        assert_eq!(p_ff.hint, ImportSourceHint::Firefox);
        assert_eq!(p_ff.root_entries[0].url, "https://ff.invalid");
        assert_eq!(p_ff.root_entries[0].username, "fox");
        assert_eq!(p_ff.root_entries[0].password.as_str(), "pw");
        assert!(p_ff.root_entries[0].fields.is_empty());

        let generic = "TITLE,EMAIL,PASSWORD,WEBSITE,NOTES,OTP,Dept\nApp,me@example.invalid,pw,https://app.invalid,note,otpauth://totp/App?secret=BBBB,Eng\n";
        let p_gen = parse_plaintext_import(generic.as_bytes(), None).unwrap();
        assert_eq!(p_gen.hint, ImportSourceHint::Generic);
        assert_eq!(p_gen.root_entries[0].username, "me@example.invalid");
        assert_eq!(p_gen.root_entries[0].url, "https://app.invalid");
        assert_eq!(p_gen.root_entries[0].fields[0].name, "Dept");
    }

    #[test]
    fn csv_enforces_depth_group_and_entry_budgets() {
        // Depth 32 passes, depth 33 fails with ResourceLimit.
        let depth_32 = (0..MAX_IMPORT_DEPTH)
            .map(|i| format!("g{i}"))
            .collect::<Vec<_>>()
            .join("/");
        let ok_csv = format!("Group,Title,Password\n{depth_32},Item,pw\n");
        let parsed = parse_plaintext_import(ok_csv.as_bytes(), None).unwrap();
        assert_eq!(parsed.group_count(), MAX_IMPORT_DEPTH);

        let depth_33 = format!("{depth_32}/extra");
        let too_deep = format!("Group,Title,Password\n{depth_33},Item,pw\n");
        assert_eq!(
            parse_plaintext_import(too_deep.as_bytes(), None).err(),
            Some(TransferError::ResourceLimit)
        );

        // Groups > MAX_IMPORT_GROUPS fails with TooManyItems.
        let mut many_groups = String::from("Group,Title,Password\n");
        for i in 0..=MAX_IMPORT_GROUPS {
            many_groups.push_str(&format!("G{i},Item{i},pw\n"));
        }
        assert_eq!(
            parse_plaintext_import(many_groups.as_bytes(), None).err(),
            Some(TransferError::TooManyItems)
        );

        // Entries > MAX_IMPORT_ENTRIES fails with TooManyItems.
        let mut many_entries = String::from("Title,Password\n");
        for i in 0..=MAX_IMPORT_ENTRIES {
            many_entries.push_str(&format!("T{i},pw\n"));
        }
        assert_eq!(
            parse_plaintext_import(many_entries.as_bytes(), None).err(),
            Some(TransferError::TooManyItems)
        );
    }
}
