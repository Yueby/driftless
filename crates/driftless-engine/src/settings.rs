use crate::receiver::validate_target;
use crate::trust::{read_json, write_json};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::io;
use std::path::PathBuf;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MultiDevicePolicy {
    #[default]
    RejectBusy,
    PreemptTrusted,
}

impl MultiDevicePolicy {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::RejectBusy => "reject_busy",
            Self::PreemptTrusted => "preempt_trusted",
        }
    }

    pub fn from_str_lossy(value: &str) -> Result<Self, String> {
        match value.trim().to_ascii_lowercase().as_str() {
            "reject_busy" => Ok(Self::RejectBusy),
            "preempt_trusted" => Ok(Self::PreemptTrusted),
            _ => Err(format!("unknown multi-device policy: {value}")),
        }
    }

    pub fn to_u8(self) -> u8 {
        match self {
            Self::RejectBusy => 0,
            Self::PreemptTrusted => 1,
        }
    }

    pub fn from_u8(value: u8) -> Self {
        match value {
            1 => Self::PreemptTrusted,
            _ => Self::RejectBusy,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct StoredAudioDevice {
    pub device_id: String,
    pub name: String,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AudioDeviceStopMode {
    #[default]
    Any,
    DefaultOnly,
}

impl AudioDeviceStopMode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Any => "any",
            Self::DefaultOnly => "default_only",
        }
    }

    pub fn from_str_lossy(value: &str) -> Result<Self, String> {
        match value.trim().to_ascii_lowercase().as_str() {
            "any" => Ok(Self::Any),
            "default_only" => Ok(Self::DefaultOnly),
            _ => Err(format!("unknown audio device stop mode: {value}")),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AppSettings {
    pub stop_on_audio_device_enabled: bool,
    pub stop_on_audio_device_mode: AudioDeviceStopMode,
    pub stop_on_audio_devices: Vec<StoredAudioDevice>,
    pub device_name: String,
    pub default_role: String,
    pub auto_enter_role: bool,
    pub auto_reconnect: bool,
    pub mute_local_on_stream: bool,
    pub close_to_tray: bool,
    pub launch_at_startup: bool,
    pub pause_on_noisy: bool,
    pub preferred_peer_pubkey: Option<String>,
    pub multi_device_policy: MultiDevicePolicy,
    pub receiver_port: u16,
    pub target_buffer_ms: f64,
    pub adaptive_jitter: bool,
    pub try_exclusive: bool,
    pub capture_mode: String,
    pub selected_device_id: Option<String>,
    pub sample_format: String,
    pub redundancy_mode: String,
    pub theme_mode: String,
    pub use_system_accent: bool,
    pub seed_color_argb: u32,
    pub color_style: String,
    pub liquid_glass_quality: String,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            stop_on_audio_device_enabled: false,
            stop_on_audio_device_mode: AudioDeviceStopMode::Any,
            stop_on_audio_devices: Vec::new(),
            device_name: String::new(),
            default_role: String::new(),
            auto_enter_role: false,
            auto_reconnect: true,
            mute_local_on_stream: false,
            close_to_tray: true,
            launch_at_startup: false,
            pause_on_noisy: true,
            preferred_peer_pubkey: None,
            multi_device_policy: MultiDevicePolicy::RejectBusy,
            receiver_port: 19480,
            target_buffer_ms: 24.0,
            adaptive_jitter: true,
            try_exclusive: false,
            capture_mode: "process_loopback".into(),
            selected_device_id: None,
            sample_format: "f32".into(),
            redundancy_mode: "auto".into(),
            theme_mode: "system".into(),
            use_system_accent: true,
            seed_color_argb: 0xFF007AFF,
            color_style: "tinted".into(),
            liquid_glass_quality: "standard".into(),
        }
    }
}

#[derive(Default)]
pub(crate) struct SettingsStore {
    storage_dir: Option<PathBuf>,
    pub(crate) settings: AppSettings,
}

impl SettingsStore {
    pub(crate) fn load_from_dir(&mut self, dir: PathBuf) -> io::Result<()> {
        let path = dir.join("settings.json");
        self.storage_dir = Some(dir);
        let Some(mut json) = read_json::<Value>(&path)? else {
            self.settings = AppSettings::default();
            return Ok(());
        };
        if let Some(fields) = json.as_object_mut() {
            let legacy_send = fields.remove("auto_connect_trusted");
            let legacy_receive = fields.remove("auto_start_receiver_on_launch");
            if !fields.contains_key("auto_enter_role")
                && !fields.contains_key("default_role")
                && (legacy_send.is_some() || legacy_receive.is_some())
            {
                let send = legacy_send.and_then(|value| value.as_bool()) == Some(true);
                let receive = legacy_receive.and_then(|value| value.as_bool()) == Some(true);
                fields.insert("auto_enter_role".into(), Value::Bool(send || receive));
                let role = if receive && !send { "receive" } else { "" };
                fields.insert("default_role".into(), Value::String(role.into()));
            }
            fields.retain(|field, value| match field.as_str() {
                "default_role" => matches!(value.as_str(), Some("" | "send" | "receive")),
                "receiver_port" => value
                    .as_u64()
                    .and_then(|port| u16::try_from(port).ok())
                    .is_some_and(|port| {
                        port != 0 && crate::usb::validate_receiver_port(port).is_ok()
                    }),
                "target_buffer_ms" => value.as_f64().is_some_and(|ms| validate_target(ms).is_ok()),
                _ => true,
            });
        }
        self.settings = serde_json::from_value(json)?;
        Self::sanitize_devices(&mut self.settings);
        Ok(())
    }

    fn sanitize_devices(settings: &mut AppSettings) {
        let mut seen = std::collections::HashSet::new();
        settings.stop_on_audio_devices.retain_mut(|device| {
            device.device_id = device.device_id.trim().to_owned();
            device.name = device.name.trim().to_owned();
            !device.device_id.is_empty() && seen.insert(device.device_id.clone())
        });
    }

    pub(crate) fn save(&mut self, mut next: AppSettings) -> io::Result<()> {
        Self::sanitize_devices(&mut next);
        if !matches!(next.default_role.as_str(), "" | "send" | "receive") {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "default role must be empty, send, or receive",
            ));
        }
        if next.receiver_port == 0 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "receiver port must be nonzero",
            ));
        }
        crate::usb::validate_receiver_port(next.receiver_port)?;
        validate_target(next.target_buffer_ms)?;
        if let Some(dir) = &self.storage_dir {
            write_json(&dir.join("settings.json"), &next)?;
        }
        self.settings = next;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::fs;

    #[test]
    fn audio_device_settings_round_trip() {
        let dir =
            std::env::temp_dir().join(format!("driftless-device-settings-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("settings.json");
        fs::write(&path, "{}").unwrap();
        let mut store = SettingsStore::default();
        store.load_from_dir(dir.clone()).unwrap();
        assert_eq!(store.settings, AppSettings::default());
        let raw = json!({
            "stop_on_audio_device_enabled": true,
            "stop_on_audio_device_mode": "default_only",
            "stop_on_audio_devices": [
                {"device_id":" B ", "name":" First "}, {"device_id":"B","name":"Duplicate"},
                {"device_id":" ","name":"Invalid"}, {"device_id":"A","name":"Second"}
            ]
        });
        fs::write(&path, raw.to_string()).unwrap();
        store.load_from_dir(dir.clone()).unwrap();
        let expected = store.settings.clone();
        assert!(expected.stop_on_audio_device_enabled);
        assert_eq!(
            expected.stop_on_audio_device_mode,
            AudioDeviceStopMode::DefaultOnly
        );
        assert_eq!(
            expected.stop_on_audio_devices,
            [
                StoredAudioDevice {
                    device_id: "B".into(),
                    name: "First".into()
                },
                StoredAudioDevice {
                    device_id: "A".into(),
                    name: "Second".into()
                },
            ]
        );
        store.save(serde_json::from_value(raw).unwrap()).unwrap();
        assert_eq!(store.settings, expected);
        store.load_from_dir(dir.clone()).unwrap();
        assert_eq!(store.settings, expected);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn loads_and_saves_role_settings() {
        let dir =
            std::env::temp_dir().join(format!("driftless-role-settings-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let mut store = SettingsStore::default();
        let path = dir.join("settings.json");
        let cases = [
            (json!({"auto_connect_trusted": true}), "", true),
            (
                json!({"auto_connect_trusted": true, "auto_start_receiver_on_launch": false}),
                "",
                true,
            ),
            (
                json!({"auto_start_receiver_on_launch": true}),
                "receive",
                true,
            ),
            (
                json!({"default_role": "send", "auto_enter_role": true}),
                "send",
                true,
            ),
            (
                json!({"default_role": "other", "auto_enter_role": true}),
                "",
                true,
            ),
            (
                json!({"auto_enter_role": false, "auto_start_receiver_on_launch": true}),
                "",
                false,
            ),
        ];

        for (input, default_role, auto_enter_role) in cases {
            write_json(&path, &input).unwrap();
            store.load_from_dir(dir.clone()).unwrap();
            assert_eq!(store.settings.default_role, default_role);
            assert_eq!(store.settings.auto_enter_role, auto_enter_role);

            store.save(store.settings.clone()).unwrap();
            let saved = read_json::<Value>(&path).unwrap().unwrap();
            assert_eq!(saved["default_role"], default_role);
            assert_eq!(saved["auto_enter_role"], auto_enter_role);
            assert!(saved.get("auto_connect_trusted").is_none());
            assert!(saved.get("auto_start_receiver_on_launch").is_none());
        }

        fs::remove_file(path).unwrap();
        fs::remove_dir(dir).unwrap();
    }
}
