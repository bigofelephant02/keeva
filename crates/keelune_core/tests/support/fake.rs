//! Reuse the platform contract fake. Add only fixture controls for Core tests.
#![allow(dead_code)]
include!("../../../keelune_platform/tests/support/fake.rs");

impl FakePlatform {
    pub fn clipboard_text(&self) -> Option<&str> {
        self.clipboard().map(|(text, _)| text)
    }

    pub fn file_bytes(&self, path: &str) -> Option<&[u8]> {
        self.files.get(path).map(|file| file.bytes.as_slice())
    }

    pub fn rewrite(&mut self, path: &str, bytes: &[u8]) {
        if let Some(file) = self.files.get_mut(path) {
            file.bytes = Zeroizing::new(bytes.to_vec());
        } else {
            self.add_file(path, bytes, true);
        }
    }

    pub fn move_file(&mut self, from: &str, to: &str) {
        let file = self.files.remove(from).expect("synthetic file exists");
        self.files.insert(to.to_owned(), file);
    }

    pub fn set_writable(&mut self, path: &str, writable: bool) {
        self.files
            .get_mut(path)
            .expect("synthetic file exists")
            .writable = writable;
    }

    pub fn references(&self) -> &BTreeMap<String, String> {
        &self.references
    }

    pub fn save_grants_are_empty(&self) -> bool {
        self.save_grants.is_empty()
    }

    pub fn keychain(&self) -> &BTreeMap<String, Zeroizing<Vec<u8>>> {
        &self.keychain
    }
}
