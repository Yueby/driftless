use crate::pairing::sanitize_peer_name;
use driftless_core::crypto::{key_fingerprint, IdentityKeypair};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Weak};
use std::time::{SystemTime, UNIX_EPOCH};

const USB_NAME_LIMIT: usize = 32;
const USB_NAMES_FILE: &str = "usb_names.json";

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TrustedPeer {
    pub pubkey_b64: String,
    pub fingerprint: String,
    pub name: String,
    pub paired_at_epoch_secs: u64,
    pub last_seen_epoch_secs: u64,
}

#[derive(Serialize, Deserialize)]
struct StoredIdentity {
    private_b64: String,
    public_b64: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct UsbName {
    serial: String,
    name: String,
}

pub struct TrustStore {
    storage_dir: Option<PathBuf>,
    default_device_name: String,
    device_name: String,
    identity: IdentityKeypair,
    peers: Vec<TrustedPeer>,
    usb_names: Vec<UsbName>,
    revocation_flags: HashMap<String, Vec<Weak<AtomicBool>>>,
}

impl TrustStore {
    pub fn new_in_memory(device_name: impl Into<String>) -> Self {
        let device_name = device_name.into();
        Self {
            storage_dir: None,
            default_device_name: device_name.clone(),
            device_name,
            identity: IdentityKeypair::generate().expect("generate Noise identity"),
            peers: Vec::new(),
            usb_names: Vec::new(),
            revocation_flags: HashMap::new(),
        }
    }

    pub fn load_default_desktop() -> Self {
        #[cfg(target_os = "android")]
        return Self::new_in_memory("Driftless");

        #[cfg(not(target_os = "android"))]
        {
            let name = ["COMPUTERNAME", "HOSTNAME"]
                .into_iter()
                .filter_map(|key| std::env::var(key).ok())
                .find(|name| !name.trim().is_empty())
                .unwrap_or_else(|| "Driftless".into());
            let mut store = Self::new_in_memory(name);
            let data_dir = std::env::var_os("DRIFTLESS_DATA_DIR")
                .filter(|path| !path.is_empty())
                .map(PathBuf::from)
                .or_else(|| {
                    std::env::var_os("LOCALAPPDATA")
                        .filter(|path| !path.is_empty())
                        .map(|path| PathBuf::from(path).join("Driftless"))
                });
            if let Some(dir) = data_dir {
                let _ = store.configure_storage(dir, None);
            }
            store
        }
    }

    pub fn configure_storage(
        &mut self,
        dir: PathBuf,
        device_name: Option<String>,
    ) -> io::Result<()> {
        fs::create_dir_all(&dir)?;
        let identity_path = dir.join("identity.json");
        let identity = read_json::<StoredIdentity>(&identity_path)?
            .map(|stored| {
                IdentityKeypair::from_base64(&stored.private_b64, &stored.public_b64)
                    .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))
            })
            .transpose()?;
        let peers = read_json(&dir.join("trusted_peers.json"))?.unwrap_or_default();
        // This display cache must not prevent the identity and trusted peers from loading.
        let mut usb_names: Vec<UsbName> = read_json(&dir.join(USB_NAMES_FILE))
            .ok()
            .flatten()
            .unwrap_or_default();
        usb_names.truncate(USB_NAME_LIMIT);
        if let Some(identity) = identity {
            self.identity = identity;
        } else {
            let (private_b64, public_b64) = self.identity.to_base64();
            write_json(
                &identity_path,
                &StoredIdentity {
                    private_b64,
                    public_b64,
                },
            )?;
        }
        self.peers = peers;
        self.usb_names = usb_names;
        self.storage_dir = Some(dir);
        if let Some(name) = device_name.filter(|name| !name.trim().is_empty()) {
            self.default_device_name = name;
            self.device_name.clone_from(&self.default_device_name);
        }
        Ok(())
    }

    pub fn identity(&self) -> &IdentityKeypair {
        &self.identity
    }

    pub fn device_name(&self) -> &str {
        &self.device_name
    }

    pub fn storage_dir(&self) -> Option<&Path> {
        self.storage_dir.as_deref()
    }

    pub fn set_device_name(&mut self, name: String) {
        if name.trim().is_empty() {
            self.device_name.clone_from(&self.default_device_name);
        } else {
            self.device_name = name;
        }
    }

    pub fn local_pubkey_b64(&self) -> String {
        self.identity.public_key_b64()
    }

    pub fn local_fingerprint(&self) -> String {
        key_fingerprint(&self.identity.public)
    }

    pub fn is_trusted(&self, pubkey_b64: &str) -> bool {
        self.peers.iter().any(|peer| peer.pubkey_b64 == pubkey_b64)
    }

    pub fn trusted_peers(&self) -> Vec<TrustedPeer> {
        self.peers.clone()
    }

    pub(crate) fn usb_name(&self, serial: &str) -> Option<&str> {
        self.usb_names
            .iter()
            .find(|entry| entry.serial == serial)
            .map(|entry| entry.name.as_str())
    }

    pub(crate) fn save_usb_name(&mut self, serial: &str, name: &str) -> io::Result<()> {
        let name = sanitize_peer_name(name, "");
        if name.is_empty()
            || self
                .usb_names
                .first()
                .is_some_and(|entry| entry.serial == serial && entry.name == name)
        {
            return Ok(());
        }
        let mut names = self.usb_names.clone();
        names.retain(|entry| entry.serial != serial);
        names.insert(
            0,
            UsbName {
                serial: serial.into(),
                name,
            },
        );
        names.truncate(USB_NAME_LIMIT);
        if let Some(dir) = &self.storage_dir {
            write_json(&dir.join(USB_NAMES_FILE), &names)?;
        }
        self.usb_names = names;
        Ok(())
    }

    pub fn remember_peer(&mut self, pubkey_b64: &str, fingerprint: &str, name: &str) {
        let _ = self.save_peer(pubkey_b64, fingerprint, name);
    }

    pub(crate) fn watch_revocation(&mut self, pubkey_b64: &str, flag: &Arc<AtomicBool>) {
        self.revocation_flags.retain(|_, flags| {
            flags.retain(|flag| flag.strong_count() != 0);
            !flags.is_empty()
        });
        self.revocation_flags
            .entry(pubkey_b64.into())
            .or_default()
            .push(Arc::downgrade(flag));
    }

    pub fn revoke_peer(&mut self, pubkey_b64: &str) -> bool {
        let Some(index) = self
            .peers
            .iter()
            .position(|peer| peer.pubkey_b64 == pubkey_b64)
        else {
            return false;
        };
        let peer = self.peers.remove(index);
        if self.persist_peers().is_err() {
            self.peers.insert(index, peer);
            return false;
        }
        if let Some(flags) = self.revocation_flags.remove(pubkey_b64) {
            for flag in flags.into_iter().filter_map(|flag| flag.upgrade()) {
                flag.store(true, Ordering::Release);
            }
        }
        true
    }

    pub(crate) fn save_peer(
        &mut self,
        pubkey_b64: &str,
        fingerprint: &str,
        name: &str,
    ) -> io::Result<()> {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();
        let previous = self.peers.clone();
        if let Some(peer) = self
            .peers
            .iter_mut()
            .find(|peer| peer.pubkey_b64 == pubkey_b64)
        {
            peer.name = name.into();
            peer.last_seen_epoch_secs = now;
        } else {
            self.peers.push(TrustedPeer {
                pubkey_b64: pubkey_b64.into(),
                fingerprint: fingerprint.into(),
                name: name.into(),
                paired_at_epoch_secs: now,
                last_seen_epoch_secs: now,
            });
        }
        self.persist_peers().inspect_err(|_| self.peers = previous)
    }

    fn persist_peers(&self) -> io::Result<()> {
        if let Some(dir) = &self.storage_dir {
            write_json(&dir.join("trusted_peers.json"), &self.peers)?;
        }
        Ok(())
    }
}

pub(crate) fn read_json<T: serde::de::DeserializeOwned>(path: &Path) -> io::Result<Option<T>> {
    match fs::read(path) {
        Ok(bytes) => serde_json::from_slice(&bytes)
            .map(Some)
            .map_err(io::Error::from),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

pub(crate) fn write_json(path: &Path, value: &impl Serialize) -> io::Result<()> {
    use std::io::Write;

    let temp = path.with_extension(format!("{}.tmp", std::process::id()));
    let bytes = serde_json::to_vec_pretty(value)?;
    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&temp)?;
    let written = file.write_all(&bytes).and_then(|()| file.sync_all());
    drop(file);
    written
        .and_then(|()| fs::rename(&temp, path))
        .inspect_err(|_| {
            let _ = fs::remove_file(&temp);
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    struct TempDir(PathBuf);
    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn reloads_identity_and_persists_peer_updates_and_revocation() {
        let mut store = TrustStore::new_in_memory("First name");
        let dir = std::env::temp_dir().join(format!(
            "driftless-trust-{}-{}",
            std::process::id(),
            store.local_fingerprint(),
        ));
        fs::create_dir(&dir).unwrap();
        let dir = TempDir(dir);
        store.configure_storage(dir.0.clone(), None).unwrap();
        let peer = TrustStore::new_in_memory("Sender");
        let pubkey = peer.local_pubkey_b64();
        let fingerprint = peer.local_fingerprint();
        store
            .save_peer(&pubkey, &fingerprint, peer.device_name())
            .unwrap();
        store
            .save_peer(&pubkey, &fingerprint, "Renamed sender")
            .unwrap();

        let mut reopened = TrustStore::new_in_memory("Other name");
        reopened
            .configure_storage(dir.0.clone(), Some("Receiver".into()))
            .unwrap();
        assert_eq!(
            reopened.identity().to_base64(),
            store.identity().to_base64()
        );
        assert_eq!(reopened.device_name(), "Receiver");
        assert_eq!(reopened.trusted_peers()[0].name, "Renamed sender");
        assert!(reopened.revoke_peer(&pubkey));
        store.configure_storage(dir.0.clone(), None).unwrap();
        assert!(store.trusted_peers().is_empty());
    }

    #[test]
    fn reloads_sanitized_usb_names_after_renaming() {
        let mut store = TrustStore::new_in_memory("Sender");
        let dir = TempDir(std::env::temp_dir().join(format!(
            "driftless-usb-names-{}-{}",
            std::process::id(),
            store.local_fingerprint(),
        )));
        store.configure_storage(dir.0.clone(), None).unwrap();
        store.save_usb_name("tablet", "Previous name").unwrap();
        store
            .save_usb_name("tablet", "  Living\u{202e}  room\u{0000} ")
            .unwrap();
        store.save_usb_name("tablet", "\u{202e} ").unwrap();
        store.save_usb_name("unnamed", " ").unwrap();

        let mut reopened = TrustStore::new_in_memory("Sender");
        reopened.configure_storage(dir.0.clone(), None).unwrap();
        assert_eq!(reopened.usb_name("tablet"), Some("Living room"));
        assert_eq!(reopened.usb_name("unnamed"), None);
        assert_eq!(reopened.usb_names.len(), 1);
    }

    #[test]
    fn usb_names_evict_the_least_recently_recorded_serial() {
        let mut store = TrustStore::new_in_memory("Sender");
        for index in 0..USB_NAME_LIMIT {
            store.save_usb_name(&index.to_string(), "Receiver").unwrap();
        }
        store.save_usb_name("0", "Receiver").unwrap();
        store.save_usb_name("new", "New receiver").unwrap();
        assert_eq!(store.usb_names.len(), USB_NAME_LIMIT);
        assert_eq!(store.usb_name("0"), Some("Receiver"));
        assert_eq!(store.usb_name("1"), None);
        assert_eq!(store.usb_name("new"), Some("New receiver"));
    }
}
