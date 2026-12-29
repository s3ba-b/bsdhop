//! Frames exchanged with the macOS host. See docs/protocol.md.

pub const MAGIC: [u8; 2] = [0xb5, 0xdb];
pub const HEADER: usize = 11;
pub const MAX_PAYLOAD: usize = 65536;
pub const VERSION: u8 = 3;
/// How many bytes of a command's output may wait for the host.
pub const WINDOW: usize = 65536;

pub mod kind {
    pub const EXEC: u8 = 0x01;
    pub const STDIN: u8 = 0x02;
    pub const SIGNAL: u8 = 0x03;
    pub const CREDIT: u8 = 0x04;
    pub const PING: u8 = 0x05;
    pub const SHUTDOWN: u8 = 0x06;
    pub const CONNECT: u8 = 0x07;
    pub const TERMINAL: u8 = 0x09;
    pub const RESIZE: u8 = 0x0a;
    pub const HELLO: u8 = 0x11;
    pub const PONG: u8 = 0x12;
    pub const STDOUT: u8 = 0x13;
    pub const STDERR: u8 = 0x14;
    pub const EXIT: u8 = 0x15;
    pub const FAILED: u8 = 0x16;
    pub const RECEIVED: u8 = 0x18;
}

#[derive(Debug, PartialEq, Eq)]
pub struct Frame {
    pub kind: u8,
    pub id: u32,
    pub payload: Vec<u8>,
}

pub fn encode(kind: u8, id: u32, payload: &[u8]) -> Vec<u8> {
    debug_assert!(payload.len() <= MAX_PAYLOAD);
    let mut bytes = Vec::with_capacity(HEADER + payload.len());
    bytes.extend_from_slice(&MAGIC);
    bytes.push(kind);
    bytes.extend_from_slice(&id.to_be_bytes());
    bytes.extend_from_slice(&(payload.len() as u32).to_be_bytes());
    bytes.extend_from_slice(payload);
    bytes
}

/// Reads a 4-byte big-endian number at `offset`.
pub fn number(bytes: &[u8], offset: usize) -> Option<u32> {
    let field = bytes.get(offset..offset + 4)?;
    Some(u32::from_be_bytes(field.try_into().ok()?))
}

/// Collects bytes and cuts them into frames.
#[derive(Default)]
pub struct Decoder {
    buffer: Vec<u8>,
}

impl Decoder {
    pub fn push(&mut self, bytes: &[u8]) {
        self.buffer.extend_from_slice(bytes);
    }

    /// Returns the next complete frame, skipping bytes that are not a frame.
    pub fn next_frame(&mut self) -> Option<Frame> {
        let mut start = 0;
        let result = loop {
            let rest = &self.buffer[start..];
            if rest.len() < HEADER {
                break None;
            }
            let length = number(rest, 7)? as usize;
            if rest[..2] != MAGIC || length > MAX_PAYLOAD {
                start += 1;
                continue;
            }
            if rest.len() < HEADER + length {
                break None;
            }
            let frame = Frame {
                kind: rest[2],
                id: number(rest, 3)?,
                payload: rest[HEADER..HEADER + length].to_vec(),
            };
            start += HEADER + length;
            break Some(frame);
        };
        self.buffer.drain(..start);
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_split_frames_and_skips_noise() {
        let mut bytes = b"noise\xb5".to_vec();
        bytes.extend(encode(kind::STDIN, 7, b"abc"));
        bytes.extend(encode(kind::PING, 0, b""));
        let mut decoder = Decoder::default();
        let mut frames = Vec::new();
        for byte in bytes {
            decoder.push(&[byte]);
            frames.extend(decoder.next_frame());
        }
        assert_eq!(
            frames,
            [
                Frame {
                    kind: kind::STDIN,
                    id: 7,
                    payload: b"abc".to_vec()
                },
                Frame {
                    kind: kind::PING,
                    id: 0,
                    payload: vec![]
                },
            ]
        );
    }
}
