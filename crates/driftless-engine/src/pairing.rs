use crate::transport::{canonical_ip, read_noise, stopped, Control};
use crate::trust::TrustStore;
use crate::Status;
use driftless_core::crypto::{NoiseHandshake, NoiseHandshakeOutcome, NoisePairPayload};
use driftless_core::protocol::ControlMessage;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io;
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::AtomicBool;
use std::sync::{Mutex, RwLock};
use std::thread;
use std::time::{Duration, Instant};

pub const PAIR_CONFIRM_TIMEOUT: Duration = Duration::from_secs(30);
pub const PAIR_REJECT_COOLDOWN: Duration = Duration::from_secs(60);
const PAIR_CONFIRM_POLL: Duration = Duration::from_millis(20);

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct PairedPeerNotice {
    pub seq: u64,
    pub name: String,
    pub host: String,
    pub port: u16,
    pub fingerprint: String,
    pub pubkey_b64: String,
    pub sas_code: String,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct PendingPairNotice {
    pub seq: u64,
    pub name: String,
    pub host: String,
    pub fingerprint: String,
    pub pubkey_b64: String,
    pub sas_code: String,
}

impl PendingPairNotice {
    pub(crate) fn new(peer: SocketAddr, name: &str, outcome: &NoiseHandshakeOutcome) -> Self {
        let host = canonical_ip(peer.ip()).to_string();
        Self {
            seq: 0,
            name: sanitize_peer_name(name, &host),
            host,
            fingerprint: outcome.remote_fingerprint.clone(),
            pubkey_b64: outcome.remote_pubkey_b64.clone(),
            sas_code: outcome.sas_code.clone(),
        }
    }
}

pub(crate) fn sanitize_peer_name(name: &str, fallback: &str) -> String {
    let mut clean = String::new();
    let mut space = false;
    let mut chars = 0;
    for ch in name.chars() {
        if ch.is_whitespace() {
            space = !clean.is_empty();
            continue;
        }
        if ch.is_control()
            || matches!(ch, '\u{061c}' | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}'
            | '\u{2066}'..='\u{2069}' | '\u{feff}')
        {
            continue;
        }
        if chars + usize::from(space) >= 32 {
            break;
        }
        if space {
            clean.push(' ');
            chars += 1;
            space = false;
        }
        clean.push(ch);
        chars += 1;
    }
    if clean.is_empty() {
        fallback.to_owned()
    } else {
        clean
    }
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct AwaitingPairNotice {
    pub name: String,
    pub sas_code: String,
}

#[derive(Default)]
pub(crate) struct PairConfirmation {
    seq: u64,
    deadline: Option<Instant>,
    decision: Option<bool>,
}

impl PairConfirmation {
    pub(crate) fn close(&mut self) {
        self.deadline = None;
        self.decision = None;
    }

    pub(crate) fn respond(&mut self, seq: u64, accept: bool) -> bool {
        if self.seq != seq
            || self.decision.is_some()
            || self
                .deadline
                .is_none_or(|deadline| Instant::now() >= deadline)
        {
            return false;
        }
        self.decision = Some(accept);
        true
    }
}

pub(crate) fn read_pair_request(
    control: &mut Control,
    first: ControlMessage,
    trust: &Mutex<TrustStore>,
    stop: &AtomicBool,
    deadline: Instant,
) -> io::Result<(NoisePairPayload, NoiseHandshakeOutcome, String)> {
    let (mut handshake, device_name) = {
        let trust = trust.lock().unwrap();
        let handshake =
            NoiseHandshake::new_responder(trust.identity()).map_err(io::Error::other)?;
        (handshake, trust.device_name().to_owned())
    };
    read_noise(&mut handshake, 1, first)?;
    control.send_noise(
        2,
        handshake
            .write_message(device_name.as_bytes())
            .map_err(io::Error::other)?,
    )?;
    let payload = read_noise(
        &mut handshake,
        3,
        control.read_handshake_until(stop, deadline)?,
    )?;
    let pair = serde_json::from_slice(&payload)?;
    let outcome = handshake.into_outcome().map_err(io::Error::other)?;
    Ok((pair, outcome, device_name))
}

pub(crate) struct PairingGate {
    timeout: Duration,
    cooldown: Duration,
    rejected: Mutex<HashMap<IpAddr, Instant>>,
}

impl PairingGate {
    pub(crate) fn new(timeout: Duration, cooldown: Duration) -> Self {
        Self {
            timeout,
            cooldown,
            rejected: Mutex::default(),
        }
    }

    pub(crate) fn is_cooling_down(&self, ip: IpAddr) -> bool {
        let mut rejected = self.rejected.lock().unwrap();
        rejected.retain(|_, since| since.elapsed() < self.cooldown);
        rejected.contains_key(&ip)
    }

    // Only the primary connection can enter this wait. Secondary connections authenticate
    // without holding the confirmation slot or writing pending_pair.
    pub(crate) fn confirm(
        &self,
        status: &RwLock<Status>,
        notice: &mut PendingPairNotice,
        ip: IpAddr,
        stop: &AtomicBool,
        mut on_wait: impl FnMut() -> Option<&'static str>,
    ) -> Result<(), &'static str> {
        if self.is_cooling_down(ip) {
            return Err("对方稍后再试");
        }
        let deadline = {
            let mut status = status.write().unwrap();
            if stopped(stop) {
                return Err("接收端已停止配对");
            }
            let deadline = Instant::now() + self.timeout;
            let confirmation = &mut status.pair_confirmation;
            confirmation.seq += 1;
            confirmation.deadline = Some(deadline);
            notice.seq = confirmation.seq;
            status.snapshot.pending_pair = Some(notice.clone());
            deadline
        };

        loop {
            let cancelled = if stopped(stop) { None } else { on_wait() };
            let mut status = status.write().unwrap();
            let confirmation = &mut status.pair_confirmation;
            let (result, cooldown) = if stopped(stop) {
                (Err("接收端已停止配对"), false)
            } else if let Some(reason) = cancelled {
                (Err(reason), false)
            } else if let Some(accept) = confirmation.decision {
                (
                    if accept {
                        Ok(())
                    } else {
                        Err("对方拒绝了配对")
                    },
                    !accept,
                )
            } else if Instant::now() >= deadline {
                (Err("等待对方确认超时"), true)
            } else {
                drop(status);
                thread::sleep(
                    deadline
                        .saturating_duration_since(Instant::now())
                        .min(PAIR_CONFIRM_POLL),
                );
                continue;
            };
            if cooldown {
                self.rejected.lock().unwrap().insert(ip, Instant::now());
            }
            confirmation.close();
            status.snapshot.pending_pair = None;
            return result;
        }
    }
}

pub(crate) fn record_incoming_pair(status: &RwLock<Status>, notice: PendingPairNotice) {
    let mut status = status.write().unwrap();
    let last = &mut status.snapshot.last_paired_peer;
    *last = Some(PairedPeerNotice {
        seq: last.as_ref().map_or(1, |notice| notice.seq + 1),
        name: notice.name,
        host: notice.host,
        port: 19480,
        fingerprint: notice.fingerprint,
        pubkey_b64: notice.pubkey_b64,
        sas_code: notice.sas_code,
    });
}

#[cfg(test)]
mod tests {
    use super::sanitize_peer_name;

    #[test]
    fn sanitizes_remote_names_and_limits_unicode_chars() {
        assert_eq!(
            sanitize_peer_name(
                "  My\n\t  \u{202e}音\u{200d}乐\u{2067}\u{feff}\u{0000}  ",
                "127.0.0.1"
            ),
            "My 音乐",
        );
        assert_eq!(
            sanitize_peer_name("\u{200b}\u{202a} \u{2069}", "127.0.0.1"),
            "127.0.0.1"
        );
        assert_eq!(
            sanitize_peer_name(&"音".repeat(40), "127.0.0.1"),
            "音".repeat(32)
        );
    }
}
