// PRD 4.3 세션 상태머신·에러 표 전 경로 검증 — Dart core의 M2 테스트망에 대응하는
// Rust 재구현용 회귀망. 인터랩(Go CLI·앱)으로는 에러 경로 재현이 느리거나 불안정하다.
use rust_lib_easy_send_app::core::protocol::{FileMeta, PeerInfo};
use rust_lib_easy_send_app::core::security::{Identity, TrustStore};
use rust_lib_easy_send_app::core::transfer::recv::{IncomingProgress, Receiver};
use rust_lib_easy_send_app::core::transfer::send::Sender;
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tempfile::TempDir;

// 끊김 테스트가 오래 걸리지 않게 줄인 값
const IDLE_TIMEOUT: Duration = Duration::from_millis(500);

type ProgressLog = Arc<Mutex<Vec<Option<IncomingProgress>>>>;

struct TestReceiver {
    receiver: Receiver,
    fingerprint: String,
    save_dir: TempDir,
    config_dir: TempDir,
    progress: ProgressLog,
}

impl TestReceiver {
    // 받는 중이거나 다 받았으면 받은 바이트, 취소·끊김 알림이면 None
    fn received_bytes(&self) -> Vec<Option<u64>> {
        let log = self.progress.lock().unwrap();
        log.iter().map(|p| p.as_ref().map(|p| p.received_bytes)).collect()
    }

    // 취소·끊김으로 대기로 돌아갈 때까지 기다린다. 완료 알림은 여기에 해당하지 않는다
    async fn wait_until_idle(&self) {
        tokio::time::timeout(Duration::from_secs(5), async {
            while matches!(self.progress.lock().unwrap().last(), Some(None)) == false {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .expect("대기 상태로 돌아가지 않음");
    }

    fn saved_files(&self) -> usize {
        std::fs::read_dir(self.save_dir.path()).unwrap().count()
    }
}

async fn start_receiver(approve: bool, approval_timeout: Option<Duration>) -> TestReceiver {
    let config_dir = TempDir::new().unwrap();
    let save_dir = TempDir::new().unwrap();
    let identity = Identity::load_or_create(config_dir.path()).unwrap();
    let trust = TrustStore::open(config_dir.path()).unwrap();
    let fingerprint = identity.fingerprint.clone();
    let progress = ProgressLog::default();
    let progress_log = progress.clone();
    let self_info = PeerInfo {
        alias: "rx".to_string(),
        device_type: "desktop".to_string(),
        fingerprint: fingerprint.clone(),
        port: 0,
    };
    let receiver = Receiver::start(
        &identity,
        Arc::new(Mutex::new(trust)),
        save_dir.path(),
        self_info,
        Arc::new(move |_req| {
            Box::pin(async move {
                if approve {
                    true
                } else {
                    false
                }
            })
        }),
        None,
        Some(Arc::new(move |progress| progress_log.lock().unwrap().push(progress))),
        approval_timeout,
        Some(IDLE_TIMEOUT),
    )
    .await
    .unwrap();
    TestReceiver {
        receiver,
        fingerprint,
        save_dir,
        config_dir,
        progress,
    }
}

fn sender_for(rx: &TestReceiver) -> (Sender, TempDir) {
    let (identity, config_dir) = new_identity();
    (sender_claiming(rx, &identity, &identity.fingerprint), config_dir)
}

fn new_identity() -> (Identity, TempDir) {
    let config_dir = TempDir::new().unwrap();
    (Identity::load_or_create(config_dir.path()).unwrap(), config_dir)
}

// identity의 인증서를 제시하면서 claimed를 자기 지문이라고 말한다
fn sender_claiming(rx: &TestReceiver, identity: &Identity, claimed: &str) -> Sender {
    let self_info = PeerInfo {
        alias: "tx".to_string(),
        device_type: "desktop".to_string(),
        fingerprint: claimed.to_string(),
        port: 53318,
    };
    let addr = format!("127.0.0.1:{}", rx.receiver.port());
    Sender::new(&addr, &rx.fingerprint, identity, self_info).unwrap()
}

fn write_file(dir: &Path, name: &str, content: &[u8]) -> std::path::PathBuf {
    let path = dir.join(name);
    std::fs::write(&path, content).unwrap();
    path
}

fn meta_of(name: &str, content: &[u8]) -> FileMeta {
    FileMeta {
        name: name.to_string(),
        size: content.len() as u64,
        mime: "application/octet-stream".to_string(),
    }
}

// 승인 → 2파일 순차 업로드 → 바이트 일치 + 충돌 시 "(1)" 부여 + TOFU 저장 (4.3 정상 경로, 4.4)
#[tokio::test]
async fn approve_two_files_saves_bytes_and_records_trust() {
    let rx = start_receiver(true, None).await;
    let (sender, tx_dir) = sender_for(&rx);

    let a = vec![0xABu8; 300_000];
    let b = b"hello easy-send".to_vec();
    let path_a = write_file(tx_dir.path(), "a.bin", &a);
    let path_b = write_file(tx_dir.path(), "b.txt", &b);
    // 수신 폴더에 같은 이름을 미리 두면 덮어쓰지 않고 "a (1).bin"이 된다
    write_file(rx.save_dir.path(), "a.bin", b"pre-existing");

    let files = HashMap::from([
        ("f1".to_string(), meta_of("a.bin", &a)),
        ("f2".to_string(), meta_of("b.txt", &b)),
    ]);
    let session = sender.prepare_upload(files).await.unwrap();
    sender
        .upload_file(&session.session_id, "f1", &session.tokens["f1"], &path_a, a.len() as u64, None)
        .await
        .unwrap();
    sender
        .upload_file(&session.session_id, "f2", &session.tokens["f2"], &path_b, b.len() as u64, None)
        .await
        .unwrap();

    assert_eq!(std::fs::read(rx.save_dir.path().join("a (1).bin")).unwrap(), a);
    assert_eq!(std::fs::read(rx.save_dir.path().join("b.txt")).unwrap(), b);
    let trusted = std::fs::read_to_string(rx.config_dir.path().join("trusted.json")).unwrap();
    assert!(trusted.contains("tx"));
}

// 디스크 버퍼(256KB)보다 크고 나누어떨어지지 않는 파일도 순서와 끝부분까지 그대로 저장된다
#[tokio::test]
async fn file_larger_than_buffer_is_saved_intact() {
    let rx = start_receiver(true, None).await;
    let (sender, tx_dir) = sender_for(&rx);
    // 덩어리의 순서가 바뀌거나 빠지면 드러나도록 위치마다 값이 다른 내용을 쓴다
    let content: Vec<u8> = (0..250_001u32).flat_map(u32::to_le_bytes).collect();
    let path = write_file(tx_dir.path(), "big.bin", &content);
    let files = HashMap::from([("f1".to_string(), meta_of("big.bin", &content))]);

    let session = sender.prepare_upload(files).await.unwrap();
    sender
        .upload_file(&session.session_id, "f1", &session.tokens["f1"], &path, content.len() as u64, None)
        .await
        .unwrap();

    assert!(std::fs::read(rx.save_dir.path().join("big.bin")).unwrap() == content);
}

// Windows에서 쓸 수 없는 글자가 든 이름도 저장된다. 다른 OS에서는 이름을 바꾸지 않는다
#[tokio::test]
async fn name_with_windows_forbidden_chars_is_saved() {
    let rx = start_receiver(true, None).await;
    let (sender, tx_dir) = sender_for(&rx);
    let content = b"minutes".to_vec();
    let path = write_file(tx_dir.path(), "source.txt", &content);
    let files = HashMap::from([("f1".to_string(), meta_of("회의 12:30.txt", &content))]);

    let session = sender.prepare_upload(files).await.unwrap();
    sender
        .upload_file(&session.session_id, "f1", &session.tokens["f1"], &path, content.len() as u64, None)
        .await
        .unwrap();

    let expected = if cfg!(windows) { "회의 12_30.txt" } else { "회의 12:30.txt" };
    let saved: Vec<_> = std::fs::read_dir(rx.save_dir.path())
        .unwrap()
        .map(|entry| entry.unwrap().file_name().into_string().unwrap())
        .collect();
    assert_eq!(saved, [expected]);
    assert_eq!(std::fs::read(rx.save_dir.path().join(expected)).unwrap(), content);
}

// 거절 = 403 (4.3 에러 표)
#[tokio::test]
async fn reject_returns_403() {
    let rx = start_receiver(false, None).await;
    let (sender, _tx_dir) = sender_for(&rx);
    let err = sender
        .prepare_upload(HashMap::from([("f1".to_string(), meta_of("x", b"x"))]))
        .await
        .unwrap_err();
    assert!(err.to_string().contains("거절"), "{err:#}");
}

// 승인 대기 초과 = 408 (4.3 에러 표) — 타임아웃 파라미터로 단축해 검증
#[tokio::test]
async fn approval_timeout_returns_408() {
    let config_dir = TempDir::new().unwrap();
    let save_dir = TempDir::new().unwrap();
    let identity = Identity::load_or_create(config_dir.path()).unwrap();
    let trust = TrustStore::open(config_dir.path()).unwrap();
    let self_info = PeerInfo {
        alias: "rx".to_string(),
        device_type: "desktop".to_string(),
        fingerprint: identity.fingerprint.clone(),
        port: 0,
    };
    let rx = TestReceiver {
        fingerprint: identity.fingerprint.clone(),
        receiver: Receiver::start(
            &identity,
            Arc::new(Mutex::new(trust)),
            save_dir.path(),
            self_info,
            Arc::new(|_req| Box::pin(futures_util::future::pending())),
            None,
            None,
            Some(Duration::from_millis(300)),
            None,
        )
        .await
        .unwrap(),
        save_dir,
        config_dir,
        progress: Default::default(),
    };
    let (sender, _tx_dir) = sender_for(&rx);
    let err = sender
        .prepare_upload(HashMap::from([("f1".to_string(), meta_of("x", b"x"))]))
        .await
        .unwrap_err();
    assert!(err.to_string().contains("초과"), "{err:#}");
}

// pending 중 새 prepare-upload = 409 busy (R4 동시 1세션)
#[tokio::test]
async fn concurrent_prepare_returns_409() {
    let rx = start_receiver(true, Some(Duration::from_secs(2))).await;
    // 첫 요청을 pending에 묶어두기 위해 승인을 지연시키는 수신자를 따로 만든다
    let config_dir = TempDir::new().unwrap();
    let save_dir = TempDir::new().unwrap();
    let identity = Identity::load_or_create(config_dir.path()).unwrap();
    let trust = TrustStore::open(config_dir.path()).unwrap();
    let self_info = PeerInfo {
        alias: "rx2".to_string(),
        device_type: "desktop".to_string(),
        fingerprint: identity.fingerprint.clone(),
        port: 0,
    };
    let slow_rx = TestReceiver {
        fingerprint: identity.fingerprint.clone(),
        receiver: Receiver::start(
            &identity,
            Arc::new(Mutex::new(trust)),
            save_dir.path(),
            self_info,
            Arc::new(|_req| {
                Box::pin(async {
                    tokio::time::sleep(Duration::from_secs(1)).await;
                    true
                })
            }),
            None,
            None,
            None,
            None,
        )
        .await
        .unwrap(),
        save_dir,
        config_dir,
        progress: Default::default(),
    };
    drop(rx);

    let (first, _d1) = sender_for(&slow_rx);
    let (second, _d2) = sender_for(&slow_rx);
    let files = HashMap::from([("f1".to_string(), meta_of("x", b"x"))]);
    let first_files = files.clone();
    let pending = tokio::spawn(async move { first.prepare_upload(first_files).await });
    tokio::time::sleep(Duration::from_millis(200)).await;
    let err = second.prepare_upload(files).await.unwrap_err();
    assert!(err.to_string().contains("busy"), "{err:#}");
    assert!(pending.await.unwrap().is_ok());
}

// 승인 대기 중에 상대가 사라져도 다음 요청을 받을 수 있다
#[tokio::test]
async fn disconnect_while_pending_returns_to_idle() {
    let config_dir = TempDir::new().unwrap();
    let save_dir = TempDir::new().unwrap();
    let identity = Identity::load_or_create(config_dir.path()).unwrap();
    let trust = TrustStore::open(config_dir.path()).unwrap();
    let self_info = PeerInfo {
        alias: "rx".to_string(),
        device_type: "desktop".to_string(),
        fingerprint: identity.fingerprint.clone(),
        port: 0,
    };
    // 첫 요청에는 답하지 않고, 두 번째 요청부터 승인한다
    let asked = Arc::new(AtomicUsize::new(0));
    let asked_count = asked.clone();
    let rx = TestReceiver {
        fingerprint: identity.fingerprint.clone(),
        receiver: Receiver::start(
            &identity,
            Arc::new(Mutex::new(trust)),
            save_dir.path(),
            self_info,
            Arc::new(move |_req| {
                let first = asked_count.fetch_add(1, Ordering::SeqCst) == 0;
                Box::pin(async move {
                    if first {
                        futures_util::future::pending::<()>().await;
                    }
                    true
                })
            }),
            None,
            None,
            None,
            None,
        )
        .await
        .unwrap(),
        save_dir,
        config_dir,
        progress: Default::default(),
    };
    let (first, _d1) = sender_for(&rx);
    let (second, _d2) = sender_for(&rx);
    let files = HashMap::from([("f1".to_string(), meta_of("x", b"x"))]);
    let first_files = files.clone();
    let pending = tokio::spawn(async move { first.prepare_upload(first_files).await });
    while asked.load(Ordering::SeqCst) == 0 {
        tokio::time::sleep(Duration::from_millis(10)).await;
    }

    pending.abort();
    tokio::time::sleep(Duration::from_millis(500)).await;

    second.prepare_upload(files).await.unwrap();
}

// 토큰 무효 = 404, 취소 후 업로드 = 404 (4.3 에러 표)
#[tokio::test]
async fn invalid_token_and_cancelled_session_return_404() {
    let rx = start_receiver(true, None).await;
    let (sender, tx_dir) = sender_for(&rx);
    let content = b"payload".to_vec();
    let path = write_file(tx_dir.path(), "x.bin", &content);
    let files = HashMap::from([("f1".to_string(), meta_of("x.bin", &content))]);

    let session = sender.prepare_upload(files.clone()).await.unwrap();
    let err = sender
        .upload_file(&session.session_id, "f1", "wrong-token", &path, content.len() as u64, None)
        .await
        .unwrap_err();
    assert!(err.to_string().contains("404"), "{err:#}");

    sender.cancel(&session.session_id).await;
    let err = sender
        .upload_file(&session.session_id, "f1", &session.tokens["f1"], &path, content.len() as u64, None)
        .await
        .unwrap_err();
    assert!(err.to_string().contains("404"), "{err:#}");
}

// 광고된 지문과 다른 인증서 = 연결 자체가 실패해야 한다 (4.4 검증 1단계)
#[tokio::test]
async fn fingerprint_mismatch_aborts_connection() {
    let rx = start_receiver(true, None).await;
    let other = TempDir::new().unwrap();
    let identity = Identity::load_or_create(other.path()).unwrap();
    let wrong_fp = identity.fingerprint.clone();
    let self_info = PeerInfo {
        alias: "tx".to_string(),
        device_type: "desktop".to_string(),
        fingerprint: wrong_fp.clone(),
        port: 53318,
    };
    let addr = format!("127.0.0.1:{}", rx.receiver.port());
    let sender = Sender::new(&addr, &wrong_fp, &identity, self_info).unwrap();
    let result = sender
        .prepare_upload(HashMap::from([("f1".to_string(), meta_of("x", b"x"))]))
        .await;
    assert!(result.is_err());
}

// 진행률은 파일이 바뀌어도 이어지고, 마지막 파일까지 받으면 완료를 한 번 알린다
#[tokio::test]
async fn progress_accumulates_over_files_then_reports_done() {
    let rx = start_receiver(true, None).await;
    let (sender, tx_dir) = sender_for(&rx);
    let a = vec![1u8; 3 << 20];
    let b = b"second".to_vec();
    let path_a = write_file(tx_dir.path(), "a.bin", &a);
    let path_b = write_file(tx_dir.path(), "b.txt", &b);
    let files = HashMap::from([
        ("f1".to_string(), meta_of("a.bin", &a)),
        ("f2".to_string(), meta_of("b.txt", &b)),
    ]);
    let session = sender.prepare_upload(files).await.unwrap();
    for (id, path, size) in [("f1", &path_a, a.len()), ("f2", &path_b, b.len())] {
        sender
            .upload_file(&session.session_id, id, &session.tokens[id], path, size as u64, None)
            .await
            .unwrap();
    }

    let total = (a.len() + b.len()) as u64;
    let bytes = rx.received_bytes();
    assert_eq!(bytes.first(), Some(&Some(0)));
    assert_eq!(bytes[bytes.len() - 2..], [Some(total), Some(total)]);
    let received: Vec<u64> = bytes.into_iter().flatten().collect();
    assert!(received.windows(2).all(|w| w[0] <= w[1]), "{received:?}");
    // 3MB를 1MB마다 알리므로 중간 진행률이 있어야 한다
    assert!(received.iter().any(|&n| n > 0 && n < a.len() as u64), "{received:?}");

    let log = rx.progress.lock().unwrap();
    let first = log.first().unwrap().as_ref().unwrap();
    assert_eq!((first.from_alias.as_str(), first.from_device_type.as_str()), ("tx", "desktop"));
    assert_eq!((first.file_name.as_str(), first.file_index, first.file_count), ("a.bin", 0, 2));
    assert_eq!(first.total_bytes, total);
    let done: Vec<bool> = log.iter().map(|p| p.as_ref().unwrap().done).collect();
    assert_eq!(done.iter().position(|&d| d), Some(log.len() - 1), "{done:?}");
    let last = log.last().unwrap().as_ref().unwrap();
    assert_eq!((last.file_name.as_str(), last.file_index), ("b.txt", 1));
}

// 쓰는 쪽을 쥐고 있는 동안 끝나지 않는 파일. 업로드를 중간에 멈춰 두는 데 쓴다
#[cfg(unix)]
fn stalled_file(dir: &Path, content: &'static [u8]) -> (std::path::PathBuf, std::sync::mpsc::Sender<()>) {
    let path = dir.join("stalled.bin");
    assert!(std::process::Command::new("mkfifo").arg(&path).status().unwrap().success());
    let (release, released) = std::sync::mpsc::channel::<()>();
    let pipe = path.clone();
    std::thread::spawn(move || {
        let mut file = std::fs::OpenOptions::new().write(true).open(pipe).unwrap();
        std::io::Write::write_all(&mut file, content).unwrap();
        let _ = released.recv();
    });
    (path, release)
}

// Windows에는 mkfifo가 없어 이름 있는 파이프를 쓴다. 이름은 PC 전체에서 겹치지 않아야 한다.
// 테스트의 런타임이 끝날 때도 파이프가 닫히도록 별도 스레드의 런타임에서 다룬다
#[cfg(windows)]
fn stalled_file(dir: &Path, content: &'static [u8]) -> (std::path::PathBuf, std::sync::mpsc::Sender<()>) {
    let unique = dir.file_name().unwrap().to_str().unwrap();
    let path = std::path::PathBuf::from(format!(r"\\.\pipe\easy-send-{unique}"));
    let (release, released) = std::sync::mpsc::channel::<()>();
    let (created, ready) = std::sync::mpsc::channel::<()>();
    let name = path.clone();
    std::thread::spawn(move || {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        runtime.block_on(async {
            let mut pipe = tokio::net::windows::named_pipe::ServerOptions::new().create(name).unwrap();
            created.send(()).unwrap();
            pipe.connect().await.unwrap();
            tokio::io::AsyncWriteExt::write_all(&mut pipe, content).await.unwrap();
            let _ = released.recv();
            pipe.disconnect().unwrap();
        });
    });
    ready.recv().unwrap();
    (path, release)
}

// 업로드 도중 취소·무응답이면 대기로 돌아가고, 받다 만 파일은 지우고, 다음 전송을 받을 수 있다
#[tokio::test]
async fn interrupted_upload_returns_to_idle() {
    for cancel in [true, false] {
        let rx = start_receiver(true, None).await;
        let (sender, tx_dir) = sender_for(&rx);
        let sender = Arc::new(sender);
        let (path, _release) = stalled_file(tx_dir.path(), b"half");
        let mut meta = meta_of("x.bin", b"half");
        meta.size *= 2;
        let files = HashMap::from([("f1".to_string(), meta)]);
        let session = sender.prepare_upload(files.clone()).await.unwrap();
        let (id, token) = (session.session_id.clone(), session.tokens["f1"].clone());
        let uploading = sender.clone();
        let upload =
            tokio::spawn(async move { uploading.upload_file(&id, "f1", &token, &path, 8, None).await });
        while rx.saved_files() == 0 {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }

        if cancel {
            upload.abort();
            sender.cancel(&session.session_id).await;
        }
        rx.wait_until_idle().await;
        tokio::time::sleep(Duration::from_millis(200)).await;

        assert_eq!(rx.saved_files(), 0, "cancel={cancel}");
        assert!(sender.prepare_upload(files).await.is_ok(), "cancel={cancel}");
    }
}

// 승인만 받고 업로드를 시작하지 않은 채 사라진 상대가 수신을 계속 막지 않는다
#[tokio::test]
async fn session_without_upload_expires() {
    let rx = start_receiver(true, None).await;
    let (sender, _tx_dir) = sender_for(&rx);
    let files = HashMap::from([("f1".to_string(), meta_of("x", b"x"))]);
    sender.prepare_upload(files.clone()).await.unwrap();
    assert!(sender.prepare_upload(files.clone()).await.is_err());

    rx.wait_until_idle().await;
    assert!(sender.prepare_upload(files).await.is_ok());
}

// 이전 세션의 만료가 그 뒤에 시작한 세션을 끝내지 않는다
#[tokio::test]
async fn expiry_of_old_session_keeps_new_session() {
    let rx = start_receiver(true, None).await;
    let (sender, tx_dir) = sender_for(&rx);
    let path = write_file(tx_dir.path(), "x", b"x");
    let files = HashMap::from([("f1".to_string(), meta_of("x", b"x"))]);
    let old = sender.prepare_upload(files.clone()).await.unwrap();
    tokio::time::sleep(IDLE_TIMEOUT * 3 / 5).await;
    sender.cancel(&old.session_id).await;
    let new = sender.prepare_upload(files).await.unwrap();
    tokio::time::sleep(IDLE_TIMEOUT * 3 / 5).await;

    sender
        .upload_file(&new.session_id, "f1", &new.tokens["f1"], &path, 1, None)
        .await
        .unwrap();
}

// 신뢰 목록에 trusted를 넣고 모든 요청을 승인하는 받는 쪽.
// 승인 창이 뜰 때마다 전달된 is_new_device를 기록한다
async fn start_receiver_trusting(trusted: &str) -> (TestReceiver, Arc<Mutex<Vec<bool>>>) {
    let (identity, config_dir) = new_identity();
    let save_dir = TempDir::new().unwrap();
    let mut trust = TrustStore::open(config_dir.path()).unwrap();
    trust.add(trusted, "known").unwrap();
    let asked = Arc::new(Mutex::new(Vec::new()));
    let asked_log = asked.clone();
    let self_info = PeerInfo {
        alias: "rx".to_string(),
        device_type: "desktop".to_string(),
        fingerprint: identity.fingerprint.clone(),
        port: 0,
    };
    let receiver = Receiver::start(
        &identity,
        Arc::new(Mutex::new(trust)),
        save_dir.path(),
        self_info,
        Arc::new(move |req| {
            asked_log.lock().unwrap().push(req.is_new_device);
            Box::pin(async { true })
        }),
        None,
        None,
        None,
        None,
    )
    .await
    .unwrap();
    let rx = TestReceiver {
        receiver,
        fingerprint: identity.fingerprint,
        save_dir,
        config_dir,
        progress: Default::default(),
    };
    (rx, asked)
}

fn trusts(rx: &TestReceiver, fingerprint: &str) -> bool {
    TrustStore::open(rx.config_dir.path()).unwrap().contains(fingerprint)
}

fn one_file() -> HashMap<String, FileMeta> {
    HashMap::from([("f1".to_string(), meta_of("x", b"x"))])
}

// 인증서를 제시하지 않는 이전 버전의 보내는 쪽. 응답의 첫 줄을 돌려준다
async fn prepare_without_certificate(rx: &TestReceiver, claimed: &str) -> String {
    use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
    use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
    use rustls::{DigitallySignedStruct, Error, SignatureScheme};
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    #[derive(Debug)]
    struct AcceptAnyServer;
    impl ServerCertVerifier for AcceptAnyServer {
        fn verify_server_cert(
            &self,
            _: &CertificateDer<'_>,
            _: &[CertificateDer<'_>],
            _: &ServerName<'_>,
            _: &[u8],
            _: UnixTime,
        ) -> Result<ServerCertVerified, Error> {
            Ok(ServerCertVerified::assertion())
        }
        fn verify_tls12_signature(
            &self,
            _: &[u8],
            _: &CertificateDer<'_>,
            _: &DigitallySignedStruct,
        ) -> Result<HandshakeSignatureValid, Error> {
            Ok(HandshakeSignatureValid::assertion())
        }
        fn verify_tls13_signature(
            &self,
            _: &[u8],
            _: &CertificateDer<'_>,
            _: &DigitallySignedStruct,
        ) -> Result<HandshakeSignatureValid, Error> {
            Ok(HandshakeSignatureValid::assertion())
        }
        fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
            rustls::crypto::ring::default_provider()
                .signature_verification_algorithms
                .supported_schemes()
        }
    }

    let config = rustls::ClientConfig::builder()
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(AcceptAnyServer))
        .with_no_client_auth();
    let tcp = tokio::net::TcpStream::connect(("127.0.0.1", rx.receiver.port())).await.unwrap();
    let mut tls = tokio_rustls::TlsConnector::from(Arc::new(config))
        .connect("localhost".try_into().unwrap(), tcp)
        .await
        .unwrap();
    let body = serde_json::json!({
        "info": { "alias": "tx", "deviceType": "desktop", "fingerprint": claimed, "port": 53318 },
        "files": { "f1": { "name": "x", "size": 1, "mime": "text/plain" } },
    })
    .to_string();
    let request = format!(
        "POST /api/v1/prepare-upload HTTP/1.1\r\nHost: x\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    );
    tls.write_all(request.as_bytes()).await.unwrap();
    let mut response = Vec::new();
    let _ = tls.read_to_end(&mut response).await;
    String::from_utf8(response).unwrap().lines().next().unwrap().to_string()
}

// 인증서로 확인된 지문은 신뢰 목록에 따라 아는 기기와 새 기기로 나뉜다 (4.4)
#[tokio::test]
async fn verified_fingerprint_is_looked_up_in_trust_list() {
    let (known, _d1) = new_identity();
    let (unknown, _d2) = new_identity();
    for (identity, is_new_device) in [(&known, false), (&unknown, true)] {
        let (rx, asked) = start_receiver_trusting(&known.fingerprint).await;
        let sender = sender_claiming(&rx, identity, &identity.fingerprint);

        sender.prepare_upload(one_file()).await.unwrap();

        assert_eq!(*asked.lock().unwrap(), [is_new_device]);
        assert!(trusts(&rx, &identity.fingerprint));
    }
}

// 다른 기기의 지문을 자기 것이라고 말하면 승인 창을 띄우지 않고 거절한다
#[tokio::test]
async fn fingerprint_of_another_device_is_rejected() {
    let (known, _d1) = new_identity();
    let (impostor, _d2) = new_identity();
    let (rx, asked) = start_receiver_trusting(&known.fingerprint).await;

    let err = sender_claiming(&rx, &impostor, &known.fingerprint)
        .prepare_upload(one_file())
        .await
        .unwrap_err();

    assert!(err.to_string().contains("거절"), "{err:#}");
    assert!(asked.lock().unwrap().is_empty());
    // 거절한 뒤에도 진짜 기기의 요청은 받는다
    let genuine = sender_claiming(&rx, &known, &known.fingerprint);
    assert!(genuine.prepare_upload(one_file()).await.is_ok());
}

// 인증서가 없는 이전 버전은 받아 주되, 신뢰된 지문을 말해도 새 기기이고 신뢰 목록에 넣지 않는다
#[tokio::test]
async fn sender_without_certificate_is_always_new_device() {
    let (known, _d1) = new_identity();
    let (unknown, _d2) = new_identity();
    for claimed in [&known.fingerprint, &unknown.fingerprint] {
        let (rx, asked) = start_receiver_trusting(&known.fingerprint).await;

        let status = prepare_without_certificate(&rx, claimed).await;

        assert_eq!(status, "HTTP/1.1 200 OK");
        assert_eq!(*asked.lock().unwrap(), [true]);
        assert!(trusts(&rx, &unknown.fingerprint) == false);
    }
}
