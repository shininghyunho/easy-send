// 4.3 수신 — 세션 상태 머신 (idle→pending→sending, 동시 1세션 R4)
use crate::core::protocol::{
    FileMeta, PeerInfo, PrepareUploadRequest, PrepareUploadResponse, API_PREFIX, APPROVAL_TIMEOUT,
    SERVICE_PORT,
};
use crate::core::security::{fingerprint_of, Identity, TrustStore};
use crate::core::transfer::FILE_BUF_SIZE;
use anyhow::Result;
use futures_util::future::BoxFuture;
use http_body_util::{BodyExt, Full, Limited};
use hyper::body::{Bytes, Incoming};
use hyper::service::service_fn;
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::TokioIo;
use rand::RngCore;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncWriteExt, BufWriter};
use tokio::net::TcpListener;
use tokio_rustls::TlsAcceptor;

// 거절한 업로드에서 읽고 버리는 최대 바이트
const REJECTED_BODY_LIMIT: usize = 64 * 1024;

// 승인 다이얼로그에 보여줄 요청 내용
pub struct TransferRequest {
    pub sender: PeerInfo,
    pub files: HashMap<String, FileMeta>,
    pub is_new_device: bool,
}

// 승인 다이얼로그에 해당. 시간 안에 결과가 없으면 408 (4.3)
pub type ApprovalFn = Arc<dyn Fn(TransferRequest) -> BoxFuture<'static, bool> + Send + Sync>;

pub struct SavedFile {
    pub path: PathBuf,
    pub from: String,
}

pub type SavedFn = Arc<dyn Fn(SavedFile) + Send + Sync>;

#[derive(Clone)]
pub struct IncomingProgress {
    pub from_alias: String,
    pub from_device_type: String,
    pub file_index: usize,
    pub file_count: usize,
    pub file_name: String,
    pub received_bytes: u64,
    pub total_bytes: u64,
    pub done: bool,
}

// 받는 중이면 Some, 모두 받으면 done이 true인 Some, 취소·연결 끊김으로 끝나면 None.
// 순서가 바뀌지 않도록 상태 잠금을 쥔 채 호출하므로 콜백은 바로 반환해야 한다
pub type ReceiveFn = Arc<dyn Fn(Option<IncomingProgress>) + Send + Sync>;

// 이 시간 동안 데이터가 오지 않으면 연결이 끊긴 것으로 본다
const IDLE_TIMEOUT: Duration = Duration::from_secs(30);

// 청크마다 알리지 않도록 이만큼 받을 때마다 알린다
const PROGRESS_STEP: u64 = 1 << 20;

enum State {
    Idle,
    Pending,
    Sending(Session),
}

struct Session {
    id: String,
    files: HashMap<String, FileMeta>,
    tokens: HashMap<String, String>,
    received: HashSet<String>,
    uploads_started: usize,
    progress: IncomingProgress,
    notified_bytes: u64,
}

struct Shared {
    self_info: PeerInfo,
    save_dir: PathBuf,
    on_approval: ApprovalFn,
    on_saved: Option<SavedFn>,
    on_progress: Option<ReceiveFn>,
    approval_timeout: Duration,
    idle_timeout: Duration,
    state: Mutex<State>,
    trust: Arc<Mutex<TrustStore>>,
    port: u16,
}

impl Shared {
    fn notify(&self, progress: Option<IncomingProgress>) {
        if let Some(on_progress) = &self.on_progress {
            on_progress(progress);
        }
    }

    // 이미 끝났거나 다른 세션으로 바뀌었으면 아무것도 하지 않는다
    fn with_session<T>(&self, id: &str, f: impl FnOnce(&mut Session) -> T) -> Option<T> {
        match &mut *self.state.lock().unwrap() {
            State::Sending(session) if session.id == id => Some(f(session)),
            _ => None,
        }
    }

    fn end_session(&self, id: &str, done: bool) -> bool {
        let mut state = self.state.lock().unwrap();
        match &*state {
            State::Sending(session) if session.id == id => {
                let last = done.then(|| IncomingProgress { done, ..session.progress.clone() });
                *state = State::Idle;
                self.notify(last);
                true
            }
            _ => false,
        }
    }

    fn add_received(&self, id: &str, bytes: u64) {
        self.with_session(id, |session| {
            session.progress.received_bytes += bytes;
            let received = session.progress.received_bytes;
            if received - session.notified_bytes >= PROGRESS_STEP
                || received == session.progress.total_bytes
            {
                session.notified_bytes = received;
                self.notify(Some(session.progress.clone()));
            }
        });
    }
}

// 상대가 연결을 끊으면 hyper가 처리 중인 함수를 도중에 버린다.
// 그때도 실행되도록 대기로 되돌리는 코드를 drop에 둔다
struct PendingGuard(Arc<Shared>);

impl Drop for PendingGuard {
    fn drop(&mut self) {
        let mut state = self.0.state.lock().unwrap();
        if matches!(*state, State::Pending) {
            *state = State::Idle;
        }
    }
}

// 다음 업로드가 시작되지 않으면 세션을 끝낸다. 업로드 도중의 끊김은 save_body가 맡는다
fn expect_upload(shared: &Arc<Shared>, id: &str, uploads_started: usize) {
    let (shared, id) = (shared.clone(), id.to_string());
    tokio::spawn(async move {
        tokio::time::sleep(shared.idle_timeout).await;
        if shared.with_session(&id, |s| s.uploads_started) == Some(uploads_started) {
            shared.end_session(&id, false);
        }
    });
}

pub struct Receiver {
    shared: Arc<Shared>,
    accept_task: tokio::task::AbortHandle,
}

impl Receiver {
    // 53318에 HTTPS 서버를 연다. 사용 중이면 임의 포트로 폴백 (4.1)
    pub async fn start(
        identity: &Identity,
        trust: Arc<Mutex<TrustStore>>,
        save_dir: &Path,
        self_info: PeerInfo,
        on_approval: ApprovalFn,
        on_saved: Option<SavedFn>,
        on_progress: Option<ReceiveFn>,
        approval_timeout: Option<Duration>,
        idle_timeout: Option<Duration>,
    ) -> Result<Receiver> {
        let listener = match TcpListener::bind(("0.0.0.0", SERVICE_PORT)).await {
            Ok(l) => l,
            Err(_) => TcpListener::bind(("0.0.0.0", 0)).await?,
        };
        let port = listener.local_addr()?.port();
        let acceptor = TlsAcceptor::from(Arc::new(identity.server_config()?));

        let shared = Arc::new(Shared {
            self_info,
            save_dir: save_dir.to_path_buf(),
            on_approval,
            on_saved,
            on_progress,
            approval_timeout: approval_timeout.unwrap_or(APPROVAL_TIMEOUT),
            idle_timeout: idle_timeout.unwrap_or(IDLE_TIMEOUT),
            state: Mutex::new(State::Idle),
            trust,
            port,
        });

        let accept_shared = shared.clone();
        let accept_task = tokio::spawn(async move {
            loop {
                let Ok((tcp, _)) = listener.accept().await else {
                    return;
                };
                let acceptor = acceptor.clone();
                let shared = accept_shared.clone();
                tokio::spawn(async move {
                    let Ok(tls) = acceptor.accept(tcp).await else {
                        return;
                    };
                    let cert_fingerprint = tls
                        .get_ref()
                        .1
                        .peer_certificates()
                        .map(|certs| fingerprint_of(&certs[0]));
                    let service = service_fn(move |req| {
                        route(shared.clone(), cert_fingerprint.clone(), req)
                    });
                    let _ = hyper::server::conn::http1::Builder::new()
                        .serve_connection(TokioIo::new(tls), service)
                        .await;
                });
            }
        })
        .abort_handle();
        Ok(Receiver { shared, accept_task })
    }

    pub fn port(&self) -> u16 {
        self.shared.port
    }

    // accept 루프 중단 = 리스너 drop → 포트 해제. 진행 중 연결은 자연 종료된다.
    pub fn stop(&self) {
        self.accept_task.abort();
    }
}

// cert_fingerprint = 보내는 쪽이 TLS에서 제시한 인증서의 지문. 이전 버전은 제시하지 않아 None이다
async fn route(
    shared: Arc<Shared>,
    cert_fingerprint: Option<String>,
    req: Request<Incoming>,
) -> Result<Response<Full<Bytes>>> {
    let path = req.uri().path().to_string();
    if req.method() != Method::POST {
        return status(StatusCode::NOT_FOUND);
    }
    let result = match path.strip_prefix(API_PREFIX) {
        Some("/info") => handle_info(shared, req).await,
        Some("/prepare-upload") => handle_prepare(shared, cert_fingerprint, req).await,
        Some("/upload") => handle_upload(shared, req).await,
        Some("/cancel") => handle_cancel(shared, req).await,
        _ => status(StatusCode::NOT_FOUND),
    };
    match result {
        Ok(res) => Ok(res),
        Err(_) => status(StatusCode::INTERNAL_SERVER_ERROR),
    }
}

async fn handle_info(shared: Arc<Shared>, req: Request<Incoming>) -> Result<Response<Full<Bytes>>> {
    let _ = req.into_body().collect().await;
    // self_info.port는 바인딩 전 값(0)일 수 있어 실제 포트로 바꿔 응답한다
    let mut info = shared.self_info.clone();
    info.port = shared.port;
    json(&info)
}

async fn handle_prepare(
    shared: Arc<Shared>,
    cert_fingerprint: Option<String>,
    req: Request<Incoming>,
) -> Result<Response<Full<Bytes>>> {
    let body = req.into_body().collect().await?.to_bytes();
    let Ok(prepare) = serde_json::from_slice::<PrepareUploadRequest>(&body) else {
        return status(StatusCode::BAD_REQUEST);
    };
    if prepare.files.is_empty() {
        return status(StatusCode::BAD_REQUEST);
    }
    // 바디의 지문은 누구나 적을 수 있으므로 인증서로 확인된 지문만 신뢰 목록에 쓴다 (4.4)
    let verified = cert_fingerprint.is_some();
    if verified && cert_fingerprint.as_ref() != Some(&prepare.info.fingerprint) {
        return status(StatusCode::FORBIDDEN);
    }

    {
        let mut state = shared.state.lock().unwrap();
        match *state {
            State::Idle => *state = State::Pending,
            _ => return status(StatusCode::CONFLICT),
        }
    }
    let _pending = PendingGuard(shared.clone());

    let request = TransferRequest {
        sender: prepare.info.clone(),
        files: prepare.files.clone(),
        is_new_device: verified == false
            || shared
                .trust
                .lock()
                .unwrap()
                .contains(&prepare.info.fingerprint)
                == false,
    };
    let approved =
        tokio::time::timeout(shared.approval_timeout, (shared.on_approval)(request)).await;
    match approved {
        Err(_) => return status(StatusCode::REQUEST_TIMEOUT),
        Ok(false) => return status(StatusCode::FORBIDDEN),
        Ok(true) => {}
    }

    if verified {
        let _ = shared
            .trust
            .lock()
            .unwrap()
            .add(&prepare.info.fingerprint, &prepare.info.alias);
    }

    let session = Session {
        id: random_hex16(),
        tokens: prepare.files.keys().map(|id| (id.clone(), random_hex16())).collect(),
        received: HashSet::new(),
        uploads_started: 0,
        progress: IncomingProgress {
            from_alias: prepare.info.alias,
            from_device_type: prepare.info.device_type,
            file_index: 0,
            file_count: prepare.files.len(),
            file_name: String::new(),
            received_bytes: 0,
            total_bytes: prepare.files.values().map(|f| f.size).fold(0, u64::saturating_add),
            done: false,
        },
        notified_bytes: 0,
        files: prepare.files,
    };
    let response = PrepareUploadResponse {
        session_id: session.id.clone(),
        tokens: session.tokens.clone(),
    };
    *shared.state.lock().unwrap() = State::Sending(session);
    expect_upload(&shared, &response.session_id, 0);
    json(&response)
}

async fn handle_upload(
    shared: Arc<Shared>,
    req: Request<Incoming>,
) -> Result<Response<Full<Bytes>>> {
    let query: HashMap<String, String> = req
        .uri()
        .query()
        .map(query_params)
        .unwrap_or_default();
    let (session_id, file_id, token) = (
        query.get("sessionId").cloned().unwrap_or_default(),
        query.get("fileId").cloned().unwrap_or_default(),
        query.get("token").cloned().unwrap_or_default(),
    );

    let started = shared.with_session(&session_id, |session| {
        let valid = token.is_empty() == false
            && session.tokens.get(&file_id) == Some(&token)
            && session.received.contains(&file_id) == false;
        if valid == false {
            return None;
        }
        let meta = session.files[&file_id].clone();
        session.uploads_started += 1;
        session.progress.file_index = session.received.len();
        session.progress.file_name = meta.name.clone();
        shared.notify(Some(session.progress.clone()));
        Some((meta, session.progress.from_alias.clone()))
    });
    let Some((meta, from_alias)) = started.flatten() else {
        // 읽지 않은 바디를 두고 닫으면 연결이 강제로 끊겨 송신자가 404를 못 받을 수 있다 (Windows 실측).
        // 큰 파일을 끝까지 받지는 않도록 읽는 양을 제한한다
        let _ = Limited::new(req.into_body(), REJECTED_BODY_LIMIT).collect().await;
        return status(StatusCode::NOT_FOUND);
    };

    let saved = save_body(
        &shared.save_dir,
        &meta,
        req.into_body(),
        shared.idle_timeout,
        |bytes| shared.add_received(&session_id, bytes),
    )
    .await;
    match saved {
        Ok(path) => {
            let remaining = shared.with_session(&session_id, |session| {
                session.received.insert(file_id);
                (session.files.len() - session.received.len(), session.uploads_started)
            });
            match remaining {
                Some((0, _)) => {
                    shared.end_session(&session_id, true);
                }
                Some((_, uploads_started)) => {
                    expect_upload(&shared, &session_id, uploads_started)
                }
                None => {}
            }
            if let Some(on_saved) = &shared.on_saved {
                on_saved(SavedFile { path, from: from_alias });
            }
            status(StatusCode::OK)
        }
        Err(_) => {
            // 수신 측 내부 오류(디스크 부족·크기 불일치)와 연결 끊김은 세션째 중단한다 (4.3 코드 500)
            shared.end_session(&session_id, false);
            status(StatusCode::INTERNAL_SERVER_ERROR)
        }
    }
}

async fn handle_cancel(
    shared: Arc<Shared>,
    req: Request<Incoming>,
) -> Result<Response<Full<Bytes>>> {
    let query: HashMap<String, String> = req
        .uri()
        .query()
        .map(query_params)
        .unwrap_or_default();
    let session_id = query.get("sessionId").cloned().unwrap_or_default();
    if shared.end_session(&session_id, false) {
        return status(StatusCode::OK);
    }
    status(StatusCode::NOT_FOUND)
}

// Windows가 파일 이름으로 받지 않는 글자는 _로 바꾸고, 장치 이름(NUL, COM1 등)에는 _를 붙인다
fn windows_safe_name(name: &str) -> String {
    let replaced: String = name
        .chars()
        .map(|c| if c.is_control() || r#"<>:"/\|?*"#.contains(c) { '_' } else { c })
        .collect();
    // 이름 끝의 점과 공백은 Windows가 없앤다
    let trimmed = replaced.trim_end_matches(['.', ' ']);
    let device = trimmed.split('.').next().unwrap_or_default().trim_end().to_uppercase();
    let is_port = (device.starts_with("COM") || device.starts_with("LPT"))
        && matches!(device.as_bytes()[3..], [b'1'..=b'9']);
    if trimmed.is_empty() || is_port || ["CON", "PRN", "AUX", "NUL"].contains(&device.as_str()) {
        return format!("_{trimmed}");
    }
    trimmed.to_string()
}

// 바디를 저장 폴더에 쓴다. 같은 이름이 있으면 "name (1).ext" 식 번호 부여 (덮어쓰기 금지, 4.3)
async fn save_body(
    save_dir: &Path,
    meta: &FileMeta,
    mut body: Incoming,
    idle_timeout: Duration,
    on_chunk: impl Fn(u64),
) -> Result<PathBuf> {
    // 경로 조작 차단 — 파일명 성분만 사용
    let name = Path::new(&meta.name)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "unnamed".to_string());
    let name = if cfg!(windows) { windows_safe_name(&name) } else { name };
    let target = resolve_collision(save_dir, &name);

    let mut file = BufWriter::with_capacity(FILE_BUF_SIZE, tokio::fs::File::create(&target).await?);
    let mut written: u64 = 0;
    let result: Result<()> = async {
        while let Some(frame) = tokio::time::timeout(idle_timeout, body.frame()).await? {
            if let Some(data) = frame?.data_ref() {
                file.write_all(data).await?;
                written += data.len() as u64;
                on_chunk(data.len() as u64);
            }
        }
        file.flush().await?;
        // 크기 불일치 = 손상된 파일을 조용히 남기지 않고 즉시 실패시킨다
        anyhow::ensure!(written == meta.size, "크기 불일치: {written} != {}", meta.size);
        Ok(())
    }
    .await;
    if let Err(e) = result {
        let _ = tokio::fs::remove_file(&target).await;
        return Err(e);
    }
    Ok(target)
}

fn resolve_collision(dir: &Path, name: &str) -> PathBuf {
    let dot = name.rfind('.').filter(|&i| i > 0);
    let (stem, ext) = match dot {
        Some(i) => (&name[..i], &name[i..]),
        None => (name, ""),
    };
    let mut candidate = dir.join(name);
    let mut n = 1;
    while candidate.exists() {
        candidate = dir.join(format!("{stem} ({n}){ext}"));
        n += 1;
    }
    candidate
}

fn query_params(query: &str) -> HashMap<String, String> {
    query
        .split('&')
        .filter_map(|pair| {
            let (k, v) = pair.split_once('=')?;
            Some((url_decode(k), url_decode(v)))
        })
        .collect()
}

// 쿼리 값은 hex 토큰·세션 ID뿐이라 %XX와 + 만 풀면 충분하다
fn url_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 2 < bytes.len() => {
                match u8::from_str_radix(&s[i + 1..i + 3], 16) {
                    Ok(b) => {
                        out.push(b);
                        i += 3;
                    }
                    Err(_) => {
                        out.push(bytes[i]);
                        i += 1;
                    }
                }
            }
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            b => {
                out.push(b);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).to_string()
}

fn random_hex16() -> String {
    let mut buf = [0u8; 16];
    rand::thread_rng().fill_bytes(&mut buf);
    hex::encode(buf)
}

fn status(code: StatusCode) -> Result<Response<Full<Bytes>>> {
    Ok(Response::builder().status(code).body(Full::default())?)
}

fn json<T: serde::Serialize>(value: &T) -> Result<Response<Full<Bytes>>> {
    Ok(Response::builder()
        .header(hyper::header::CONTENT_TYPE, "application/json")
        .body(Full::from(serde_json::to_vec(value)?))?)
}

#[cfg(test)]
mod tests {
    use super::windows_safe_name;

    #[test]
    fn windows_safe_name_replaces_only_unusable_names() {
        for (name, expected) in [
            ("보고서 (1).txt", "보고서 (1).txt"),
            ("a<b>c:d\"e/f\\g|h?i*j.txt", "a_b_c_d_e_f_g_h_i_j.txt"),
            ("a\tb.txt", "a_b.txt"),
            ("끝에 점과 공백. .", "끝에 점과 공백"),
            ("...", "_"),
            ("NUL", "_NUL"),
            ("con.tar.gz", "_con.tar.gz"),
            ("COM1.txt", "_COM1.txt"),
            ("COM10.txt", "COM10.txt"),
            ("console.txt", "console.txt"),
        ] {
            assert_eq!(windows_safe_name(name), expected, "{name:?}");
        }
    }
}
