pub mod recv;
pub mod send;

// 디스크를 한 번에 읽고 쓰는 크기. tokio는 파일을 읽고 쓸 때마다 작업을 다른 스레드로 넘기므로
// 단위가 작으면(기본 읽기 4KB, TLS 레코드 16KB) 넘기는 비용이 전송 속도를 제한한다
const FILE_BUF_SIZE: usize = 256 * 1024;
