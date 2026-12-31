// 4.4 보안 — 기기 ID = 자체서명 인증서 지문(SHA-256 hex), TOFU 신뢰 목록
use anyhow::{Context, Result};
use rustls::client::danger::HandshakeSignatureValid;
use rustls::crypto::CryptoProvider;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{DigitallySignedStruct, DistinguishedName, SignatureScheme};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use time::format_description::well_known::Rfc3339;
use time::OffsetDateTime;

// 지문 = 인증서 DER 바이트의 SHA-256 (hex 64자리, 소문자)
pub fn fingerprint_of(der: &[u8]) -> String {
    hex::encode(Sha256::digest(der))
}

pub struct Identity {
    pub cert_der: Vec<u8>,
    key_pem: String,
    pub fingerprint: String,
}

impl Identity {
    // dir의 cert.pem/key.pem을 읽고, 없으면 생성해 저장한다
    pub fn load_or_create(dir: &Path) -> Result<Identity> {
        let cert_path = dir.join("cert.pem");
        let key_path = dir.join("key.pem");

        if cert_path.exists() {
            let cert_pem = fs::read(&cert_path).context("저장된 인증서 로드 실패")?;
            let key_pem = fs::read_to_string(&key_path).context("저장된 키 로드 실패")?;
            let cert_der = rustls_pemfile::certs(&mut cert_pem.as_slice())
                .next()
                .context("cert.pem에 인증서가 없습니다")??;
            return Ok(Identity {
                fingerprint: fingerprint_of(&cert_der),
                cert_der: cert_der.to_vec(),
                key_pem,
            });
        }

        fs::create_dir_all(dir)?;
        let key = rcgen::KeyPair::generate()?;
        let mut params = rcgen::CertificateParams::default();
        params.distinguished_name = rcgen::DistinguishedName::new();
        params
            .distinguished_name
            .push(rcgen::DnType::CommonName, "easy-send");
        let cert = params.self_signed(&key)?;
        fs::write(&cert_path, cert.pem())?;
        fs::write(&key_path, key.serialize_pem())?;
        Ok(Identity {
            fingerprint: fingerprint_of(cert.der()),
            cert_der: cert.der().to_vec(),
            key_pem: key.serialize_pem(),
        })
    }

    pub fn server_config(&self) -> Result<rustls::ServerConfig> {
        let (cert_chain, key) = self.cert_and_key()?;
        let config = rustls::ServerConfig::builder()
            .with_client_cert_verifier(Arc::new(OptionalClientCert {
                provider: rustls::crypto::ring::default_provider(),
            }))
            .with_single_cert(cert_chain, key)?;
        Ok(config)
    }

    pub fn cert_and_key(&self) -> Result<(Vec<CertificateDer<'static>>, PrivateKeyDer<'static>)> {
        let key = rustls_pemfile::private_key(&mut self.key_pem.as_bytes())?
            .context("key.pem에 키가 없습니다")?;
        Ok((vec![CertificateDer::from(self.cert_der.clone())], key))
    }
}

// 보내는 쪽에 인증서를 요청하되, 인증서를 제시하지 않는 이전 버전도 연결은 받는다.
// 여기서는 개인키를 가졌는지(서명)만 확인하고, 지문 비교는 recv의 handle_prepare가 한다
#[derive(Debug)]
struct OptionalClientCert {
    provider: CryptoProvider,
}

impl ClientCertVerifier for OptionalClientCert {
    fn client_auth_mandatory(&self) -> bool {
        false
    }

    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }

    fn verify_client_cert(
        &self,
        _end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _now: UnixTime,
    ) -> std::result::Result<ClientCertVerified, rustls::Error> {
        Ok(ClientCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct TrustedDevice {
    pub alias: String,
    pub trusted_at: String,
}

// (지문, alias, 최초 승인 시각)을 로컬 JSON에 저장
pub struct TrustStore {
    path: PathBuf,
    devices: HashMap<String, TrustedDevice>,
}

impl TrustStore {
    pub fn open(dir: &Path) -> Result<TrustStore> {
        let path = dir.join("trusted.json");
        let devices = match fs::read(&path) {
            // 파싱 불가(Dart 시절 배열 포맷 등)면 빈 스토어로 시작 — TOFU 재승인으로 복구된다
            Ok(data) => serde_json::from_slice(&data).unwrap_or_default(),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => HashMap::new(),
            Err(e) => return Err(e.into()),
        };
        Ok(TrustStore { path, devices })
    }

    pub fn contains(&self, fingerprint: &str) -> bool {
        self.devices.contains_key(fingerprint)
    }

    // trustedAt은 최초 승인 시각이므로 이미 아는 기기는 덮어쓰지 않는다 (4.4)
    pub fn add(&mut self, fingerprint: &str, alias: &str) -> Result<()> {
        if self.contains(fingerprint) {
            return Ok(());
        }
        self.devices.insert(
            fingerprint.to_string(),
            TrustedDevice {
                alias: alias.to_string(),
                trusted_at: OffsetDateTime::now_utc().format(&Rfc3339)?,
            },
        );
        self.save()
    }

    pub fn remove(&mut self, fingerprint: &str) -> Result<()> {
        if self.devices.remove(fingerprint).is_none() {
            return Ok(());
        }
        self.save()
    }

    pub fn all(&self) -> Vec<(String, TrustedDevice)> {
        let mut list: Vec<(String, TrustedDevice)> = self
            .devices
            .iter()
            .map(|(fp, dev)| (fp.clone(), dev.clone()))
            .collect();
        list.sort_by(|a, b| a.1.trusted_at.cmp(&b.1.trusted_at));
        list
    }

    fn save(&self) -> Result<()> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent)?;
        }
        fs::write(&self.path, serde_json::to_vec_pretty(&self.devices)?)?;
        Ok(())
    }
}
