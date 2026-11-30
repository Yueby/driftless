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

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AppSettings {
    pub device_name: String,
    pub auto_connect_trusted: bool,
    pub auto_start_receiver_on_launch: bool,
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
            device_name: String::new(),
            auto_connect_trusted: false,
            auto_start_receiver_on_launch: false,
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
            fields.retain(|field, value| match field.as_str() {
                "receiver_port" => value
                    .as_u64()
                    .is_some_and(|port| (1..=u64::from(u16::MAX)).contains(&port)),
                "target_buffer_ms" => value.as_f64().is_some_and(|ms| validate_target(ms).is_ok()),
                _ => true,
            });
        }
        self.settings = serde_json::from_value(json)?;
        Ok(())
    }

    pub(crate) fn save(&mut self, next: AppSettings) -> io::Result<()> {
        if next.receiver_port == 0 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "receiver port must be nonzero",
            ));
        }
        validate_target(next.target_buffer_ms)?;
        if let Some(dir) = &self.storage_dir {
            write_json(&dir.join("settings.json"), &next)?;
        }
        self.settings = next;
        Ok(())
    }
}
