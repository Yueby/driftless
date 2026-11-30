use base64::{engine::general_purpose::STANDARD, Engine as _};
use chacha20poly1305::{aead::AeadInPlace, ChaCha20Poly1305, KeyInit, Tag};
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::protocol::{flags, MediaHeader, AEAD_TAG_LEN, MAX_SAFE_UDP_PAYLOAD, MEDIA_HEADER_LEN};

pub const NOISE_PARAMS: &str = "Noise_XX_25519_ChaChaPoly_BLAKE2s";
pub const MEDIA_KEY_LEN: usize = 32;

#[derive(Debug, Error)]
pub enum CryptoError {
    #[error("Noise handshake error: {0}")]
    Noise(String),
    #[error("invalid or unauthenticated media packet")]
    Aead,
    #[error("invalid key length")]
    InvalidKey,
    #[error("invalid base64: {0}")]
    Base64(#[from] base64::DecodeError),
}

impl From<snow::Error> for CryptoError {
    fn from(error: snow::Error) -> Self {
        Self::Noise(error.to_string())
    }
}

pub struct IdentityKeypair {
    pub private: [u8; 32],
    pub public: [u8; 32],
}

impl IdentityKeypair {
    pub fn generate() -> Result<Self, CryptoError> {
        let keypair = snow::Builder::new(NOISE_PARAMS.parse()?).generate_keypair()?;
        Ok(Self {
            private: keypair
                .private
                .try_into()
                .map_err(|_| CryptoError::InvalidKey)?,
            public: keypair
                .public
                .try_into()
                .map_err(|_| CryptoError::InvalidKey)?,
        })
    }

    pub fn from_base64(private_b64: &str, public_b64: &str) -> Result<Self, CryptoError> {
        Ok(Self {
            private: decode_key(private_b64)?,
            public: decode_key(public_b64)?,
        })
    }

    pub fn to_base64(&self) -> (String, String) {
        (STANDARD.encode(self.private), self.public_key_b64())
    }

    pub fn public_key_b64(&self) -> String {
        STANDARD.encode(self.public)
    }
}

fn decode_key(encoded: &str) -> Result<[u8; 32], CryptoError> {
    STANDARD
        .decode(encoded)?
        .try_into()
        .map_err(|_| CryptoError::InvalidKey)
}

pub fn key_fingerprint(public_key: &[u8]) -> String {
    let mut folded = [0; 4];
    for (index, byte) in public_key.iter().enumerate() {
        folded[index % 4] ^= byte;
    }
    let [a, b, c, d] = folded;
    format!("{a:02X}{b:02X}-{c:02X}{d:02X}")
}

pub fn generate_media_key() -> Result<[u8; MEDIA_KEY_LEN], CryptoError> {
    Ok(IdentityKeypair::generate()?.private)
}

pub struct NoiseHandshake(snow::HandshakeState);

pub struct NoiseHandshakeOutcome {
    pub remote_static_pubkey: [u8; 32],
    pub remote_pubkey_b64: String,
    pub remote_fingerprint: String,
    pub sas_code: String,
}

impl NoiseHandshake {
    pub fn new_initiator(local: &IdentityKeypair) -> Result<Self, CryptoError> {
        Ok(Self(
            snow::Builder::new(NOISE_PARAMS.parse()?)
                .local_private_key(&local.private)?
                .build_initiator()?,
        ))
    }

    pub fn new_responder(local: &IdentityKeypair) -> Result<Self, CryptoError> {
        Ok(Self(
            snow::Builder::new(NOISE_PARAMS.parse()?)
                .local_private_key(&local.private)?
                .build_responder()?,
        ))
    }

    pub fn write_message(&mut self, payload: &[u8]) -> Result<Vec<u8>, CryptoError> {
        let mut buffer = [0; 4096];
        let len = self.0.write_message(payload, &mut buffer)?;
        Ok(buffer[..len].to_vec())
    }

    pub fn read_message(&mut self, message: &[u8]) -> Result<Vec<u8>, CryptoError> {
        let mut buffer = [0; 4096];
        let len = self.0.read_message(message, &mut buffer)?;
        Ok(buffer[..len].to_vec())
    }

    pub fn is_finished(&self) -> bool {
        self.0.is_handshake_finished()
    }

    pub fn remote_static_pubkey(&self) -> Result<[u8; 32], CryptoError> {
        self.0
            .get_remote_static()
            .ok_or(CryptoError::InvalidKey)?
            .try_into()
            .map_err(|_| CryptoError::InvalidKey)
    }

    pub fn into_outcome(self) -> Result<NoiseHandshakeOutcome, CryptoError> {
        if !self.is_finished() {
            return Err(CryptoError::Noise("handshake is incomplete".into()));
        }
        let remote_static_pubkey = self.remote_static_pubkey()?;
        let hash = self.0.get_handshake_hash();
        let sas = u32::from_le_bytes(hash[..4].try_into().unwrap()) % 1_000_000;
        Ok(NoiseHandshakeOutcome {
            remote_static_pubkey,
            remote_pubkey_b64: STANDARD.encode(remote_static_pubkey),
            remote_fingerprint: key_fingerprint(&remote_static_pubkey),
            sas_code: format!("{:03}-{:03}", sas / 1_000, sas % 1_000),
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct NoisePairPayload {
    pub device_name: String,
    pub media_key_b64: String,
}

#[derive(Clone)]
pub struct MediaCipher(ChaCha20Poly1305);

impl std::fmt::Debug for MediaCipher {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("MediaCipher")
            .finish_non_exhaustive()
    }
}

impl MediaCipher {
    pub fn new(key: &[u8; MEDIA_KEY_LEN]) -> Self {
        Self(ChaCha20Poly1305::new(key.into()))
    }

    pub fn encrypt_packet_in_place(
        &self,
        header: &MediaHeader,
        packet: &mut [u8],
    ) -> Result<usize, CryptoError> {
        let payload_len = checked_payload_len(header)?;
        let wire_len = MEDIA_HEADER_LEN + payload_len + AEAD_TAG_LEN;
        let packet = packet.get_mut(..wire_len).ok_or(CryptoError::Aead)?;
        let (aad, body) = packet.split_at_mut(MEDIA_HEADER_LEN);
        let (payload, tag_bytes) = body.split_at_mut(payload_len);
        header.encode(aad).map_err(|_| CryptoError::Aead)?;
        let tag = self
            .0
            .encrypt_in_place_detached(&build_nonce(header).into(), aad, payload)
            .map_err(|_| CryptoError::Aead)?;
        tag_bytes.copy_from_slice(&tag);
        Ok(wire_len)
    }

    pub fn decrypt_packet_in_place(
        &self,
        header: &MediaHeader,
        packet: &mut [u8],
    ) -> Result<usize, CryptoError> {
        let payload_len = checked_payload_len(header)?;
        if MediaHeader::decode(packet).as_ref().ok() != Some(header) {
            return Err(CryptoError::Aead);
        }
        let (aad, body) = packet.split_at_mut(MEDIA_HEADER_LEN);
        let (payload, tag_bytes) = body.split_at_mut(payload_len);
        self.0
            .decrypt_in_place_detached(
                &build_nonce(header).into(),
                aad,
                payload,
                Tag::from_slice(tag_bytes),
            )
            .map_err(|_| CryptoError::Aead)?;
        Ok(payload_len)
    }
}

fn checked_payload_len(header: &MediaHeader) -> Result<usize, CryptoError> {
    let payload_len = usize::from(header.payload_len);
    if header.flags & flags::ENCRYPTED == 0 || payload_len > MAX_SAFE_UDP_PAYLOAD {
        return Err(CryptoError::Aead);
    }
    Ok(payload_len)
}

fn build_nonce(header: &MediaHeader) -> [u8; 12] {
    let mut nonce = [0; 12];
    nonce[..4].copy_from_slice(&header.stream_id.to_le_bytes());
    nonce[4..8].copy_from_slice(&header.seq.to_le_bytes());
    nonce[8..10].copy_from_slice(&header.format_gen.to_le_bytes());
    nonce[10] = u8::from(header.flags & flags::DUPLICATE != 0);
    nonce
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn noise_xx_exchanges_identities_and_derives_a_shared_sas() {
        let client_keys = IdentityKeypair::generate().unwrap();
        let server_keys = IdentityKeypair::generate().unwrap();
        let (private, public) = client_keys.to_base64();
        let decoded = IdentityKeypair::from_base64(&private, &public).unwrap();
        assert!(client_keys.private == decoded.private);
        assert_eq!(client_keys.public, decoded.public);
        let mut client = NoiseHandshake::new_initiator(&client_keys).unwrap();
        let mut server = NoiseHandshake::new_responder(&server_keys).unwrap();
        assert!(NoiseHandshake::new_initiator(&client_keys)
            .unwrap()
            .into_outcome()
            .is_err());

        let message = client.write_message(&[]).unwrap();
        assert!(server.read_message(&message).unwrap().is_empty());
        let message = server.write_message(&[]).unwrap();
        assert!(client.read_message(&message).unwrap().is_empty());
        let payload = NoisePairPayload {
            device_name: "Client".into(),
            media_key_b64: STANDARD.encode(generate_media_key().unwrap()),
        };
        let json = serde_json::to_vec(&payload).unwrap();
        let message = client.write_message(&json).unwrap();
        let received: NoisePairPayload =
            serde_json::from_slice(&server.read_message(&message).unwrap()).unwrap();
        assert!(received == payload);

        let client = client.into_outcome().unwrap();
        let server = server.into_outcome().unwrap();
        assert_eq!(client.remote_static_pubkey, server_keys.public);
        assert_eq!(server.remote_static_pubkey, client_keys.public);
        assert_eq!(client.remote_pubkey_b64, server_keys.public_key_b64());
        assert_eq!(
            client.remote_fingerprint,
            key_fingerprint(&server_keys.public)
        );
        assert_eq!(
            key_fingerprint(&[0xAB, 0xCD, 0xEF, 0x01, 0x02]),
            "A9CD-EF01"
        );
        assert_eq!(client.sas_code, server.sas_code);
        assert_eq!(client.sas_code.len(), 7);
        assert_eq!(client.sas_code.as_bytes()[3], b'-');
    }

    #[test]
    fn media_encryption_authenticates_header_and_separates_duplicate_nonces() {
        let cipher = MediaCipher::new(&[7; MEDIA_KEY_LEN]);
        let header = MediaHeader {
            flags: flags::ENCRYPTED,
            stream_id: 0x1234_5678,
            format_gen: 0xabcd,
            payload_len: 3,
            seq: 0x9876_5432,
            sample_counter: 10,
            tx_timestamp_us: 20,
        };
        let duplicate = MediaHeader {
            flags: header.flags | flags::DUPLICATE,
            ..header
        };
        assert_eq!(
            build_nonce(&header),
            [0x78, 0x56, 0x34, 0x12, 0x32, 0x54, 0x76, 0x98, 0xcd, 0xab, 0, 0]
        );
        assert_eq!(build_nonce(&duplicate)[10], 1);

        const WIRE_LEN: usize = MEDIA_HEADER_LEN + 3 + AEAD_TAG_LEN;
        let mut primary = [0; WIRE_LEN];
        primary[MEDIA_HEADER_LEN..][..3].copy_from_slice(b"pcm");
        let mut redundant = primary;
        assert_eq!(
            cipher
                .encrypt_packet_in_place(&header, &mut primary)
                .unwrap(),
            WIRE_LEN
        );
        assert_eq!(
            cipher
                .encrypt_packet_in_place(&duplicate, &mut redundant)
                .unwrap(),
            WIRE_LEN
        );
        assert_ne!(
            primary[MEDIA_HEADER_LEN..][..3],
            redundant[MEDIA_HEADER_LEN..][..3]
        );

        let mut tampered = primary;
        tampered[24] ^= 1;
        let tampered_header = MediaHeader::decode(&tampered).unwrap();
        assert!(cipher
            .decrypt_packet_in_place(&tampered_header, &mut tampered)
            .is_err());
        let mut tampered = primary;
        tampered[WIRE_LEN - 1] ^= 1;
        assert!(cipher
            .decrypt_packet_in_place(&header, &mut tampered)
            .is_err());
        assert!(cipher
            .decrypt_packet_in_place(&header, &mut primary[..WIRE_LEN - 1])
            .is_err());
        assert_eq!(
            cipher
                .decrypt_packet_in_place(&header, &mut primary)
                .unwrap(),
            3
        );
        assert_eq!(
            cipher
                .decrypt_packet_in_place(&duplicate, &mut redundant)
                .unwrap(),
            3
        );
        assert_eq!(&primary[MEDIA_HEADER_LEN..][..3], b"pcm");
        assert_eq!(&redundant[MEDIA_HEADER_LEN..][..3], b"pcm");
    }
}
