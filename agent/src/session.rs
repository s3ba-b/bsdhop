//! Runs commands for the host and passes their input and output.

use std::collections::HashMap;
use std::ffi::OsString;
use std::io::{self, Read, Write};
use std::os::unix::ffi::OsStringExt;
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;

use crate::frame::{Decoder, Frame, HEADER, VERSION, WINDOW, encode, kind, number};

const PATH: &str = "/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin";

type Output = Arc<Mutex<Box<dyn Write + Send>>>;
type Running = Arc<Mutex<HashMap<u32, Handle>>>;

/// What the session needs to reach a running command.
struct Handle {
    process_group: libc::pid_t,
    input: Sender<Vec<u8>>,
    credit: Arc<Credit>,
}

/// Counts how many bytes of output may still be sent to the host.
struct Credit {
    available: Mutex<usize>,
    changed: Condvar,
}

impl Credit {
    fn add(&self, bytes: usize) {
        *self.available.lock().unwrap() += bytes;
        self.changed.notify_all();
    }

    /// Waits for credit and takes up to `most` bytes of it.
    fn take(&self, most: usize) -> usize {
        let mut available = self.available.lock().unwrap();
        while *available == 0 {
            available = self.changed.wait(available).unwrap();
        }
        let taken = most.min(*available);
        *available -= taken;
        taken
    }
}

fn send(output: &Output, kind: u8, id: u32, payload: &[u8]) -> io::Result<()> {
    output.lock().unwrap().write_all(&encode(kind, id, payload))
}

/// Serves the host until the port is closed or fails.
pub fn serve(
    mut input: impl Read,
    output: impl Write + Send + 'static,
    mut shut_down: impl FnMut() -> io::Result<()>,
) -> io::Result<()> {
    let output: Output = Arc::new(Mutex::new(Box::new(output)));
    let running = Running::default();
    let mut decoder = Decoder::default();
    let mut buffer = [0; 16384];

    send(&output, kind::HELLO, 0, &[VERSION])?;
    loop {
        let count = input.read(&mut buffer)?;
        if count == 0 {
            return Ok(());
        }
        decoder.push(&buffer[..count]);
        while let Some(frame) = decoder.next_frame() {
            if frame.kind == kind::PING {
                send(&output, kind::PONG, 0, &[VERSION])?;
                continue;
            }
            let size = (HEADER + frame.payload.len()) as u32;
            send(&output, kind::RECEIVED, 0, &size.to_be_bytes())?;
            match frame.kind {
                kind::EXEC => start(frame, &output, &running)?,
                kind::SHUTDOWN => shut_down()?,
                _ => pass_on(frame, &running),
            }
        }
    }
}

/// Handles a frame for a command that is already running.
fn pass_on(frame: Frame, running: &Running) {
    let running = running.lock().unwrap();
    // The command may have just ended.
    let Some(handle) = running.get(&frame.id) else { return };
    match frame.kind {
        kind::STDIN => drop(handle.input.send(frame.payload)),
        kind::CREDIT => handle.credit.add(number(&frame.payload, 0).unwrap_or(0) as usize),
        kind::SIGNAL => {
            if let Some(&signal) = frame.payload.first() {
                // SAFETY: killpg has no memory effects. The process is not
                // reaped before it leaves `running`, so the id is still its own.
                unsafe { libc::killpg(handle.process_group, signal.into()) };
            }
        }
        _ => {}
    }
}

fn start(frame: Frame, output: &Output, running: &Running) -> io::Result<()> {
    let id = frame.id;
    let mut child = match spawn(&frame.payload) {
        Ok(child) => child,
        Err((program, error)) => {
            let code = if error.kind() == io::ErrorKind::NotFound { 127 } else { 126 };
            let mut payload = vec![code];
            payload.extend(format!("{program}: {error}").bytes());
            return send(output, kind::FAILED, id, &payload);
        }
    };

    let credit = Arc::new(Credit { available: Mutex::new(WINDOW), changed: Condvar::new() });
    let (sender, receiver) = channel();
    let handle = Handle {
        process_group: child.id() as libc::pid_t,
        input: sender,
        credit: credit.clone(),
    };
    running.lock().unwrap().insert(id, handle);

    let stdin = child.stdin.take().unwrap();
    let to_host = output.clone();
    thread::spawn(move || feed(stdin, receiver, id, &to_host));

    let stdout = forward(child.stdout.take().unwrap(), kind::STDOUT, id, output, &credit);
    let stderr = forward(child.stderr.take().unwrap(), kind::STDERR, id, output, &credit);

    let (output, running) = (output.clone(), running.clone());
    thread::spawn(move || {
        // The exit code goes last, after all output.
        let _ = stdout.join();
        let _ = stderr.join();
        let code = finish(child, id, &running);
        let _ = send(&output, kind::EXIT, id, &[code]);
    });
    Ok(())
}

fn spawn(payload: &[u8]) -> Result<Child, (String, io::Error)> {
    let payload = payload.strip_suffix(b"\0").unwrap_or(payload);
    let mut words = payload.split(|&byte| byte == 0).map(|word| OsString::from_vec(word.to_vec()));
    let program = words.next().unwrap_or_default();
    Command::new(&program)
        .args(words)
        .env_clear()
        .envs([
            ("PATH", PATH),
            ("HOME", "/root"),
            ("USER", "root"),
            ("LOGNAME", "root"),
            ("SHELL", "/bin/sh"),
            ("LANG", "C.UTF-8"),
        ])
        .current_dir("/")
        .process_group(0)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|error| (program.to_string_lossy().into_owned(), error))
}

/// Writes the host's input to the command and reports how much was consumed.
fn feed(stdin: ChildStdin, receiver: Receiver<Vec<u8>>, id: u32, output: &Output) {
    let mut stdin = Some(stdin);
    for data in receiver {
        if data.is_empty() {
            stdin = None;
            continue;
        }
        // A command may stop reading its input. The rest is then dropped.
        if stdin.as_mut().is_some_and(|stdin| stdin.write_all(&data).is_err()) {
            stdin = None;
        }
        if send(output, kind::CREDIT, id, &(data.len() as u32).to_be_bytes()).is_err() {
            return;
        }
    }
}

fn forward(
    mut source: impl Read + Send + 'static,
    kind: u8,
    id: u32,
    output: &Output,
    credit: &Arc<Credit>,
) -> thread::JoinHandle<()> {
    let (output, credit) = (output.clone(), credit.clone());
    thread::spawn(move || {
        let mut buffer = [0; 16384];
        loop {
            let allowed = credit.take(buffer.len());
            let count = source.read(&mut buffer[..allowed]).unwrap_or(0);
            credit.add(allowed - count);
            if count == 0 || send(&output, kind, id, &buffer[..count]).is_err() {
                return;
            }
        }
    })
}

/// Waits for the command to end and returns its exit code.
fn finish(mut child: Child, id: u32, running: &Running) -> u8 {
    // WNOWAIT keeps the process id reserved until the command has left
    // `running`, so a late signal cannot hit another process.
    // SAFETY: siginfo_t is a plain C struct that waitid fills in.
    unsafe {
        let mut info: libc::siginfo_t = std::mem::zeroed();
        libc::waitid(libc::P_PID, child.id() as _, &mut info, libc::WEXITED | libc::WNOWAIT);
    }
    running.lock().unwrap().remove(&id);
    match child.wait() {
        Ok(status) => status.code().unwrap_or_else(|| 128 + status.signal().unwrap_or(0)) as u8,
        Err(_) => 255,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixStream;
    use std::time::Duration;

    struct Host {
        stream: UnixStream,
        decoder: Decoder,
    }

    impl Host {
        fn new() -> Self {
            let (stream, agent) = UnixStream::pair().unwrap();
            stream.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
            let output = agent.try_clone().unwrap();
            thread::spawn(move || serve(agent, output, || Ok(())));
            let mut host = Host { stream, decoder: Decoder::default() };
            assert_eq!(host.next().kind, kind::HELLO);
            host
        }

        fn send(&mut self, kind: u8, id: u32, payload: &[u8]) {
            self.stream.write_all(&encode(kind, id, payload)).unwrap();
        }

        fn next(&mut self) -> Frame {
            loop {
                if let Some(frame) = self.decoder.next_frame() {
                    return frame;
                }
                let mut buffer = [0; 4096];
                let count = self.stream.read(&mut buffer).unwrap();
                assert_ne!(count, 0, "the agent closed the port");
                self.decoder.push(&buffer[..count]);
            }
        }

        /// Collects output until the command ends; returns stdout, stderr and the last frame.
        fn finish(&mut self, id: u32) -> (Vec<u8>, Vec<u8>, Frame) {
            let (mut out, mut err) = (Vec::new(), Vec::new());
            loop {
                let frame = self.next();
                if frame.id != id {
                    continue;
                }
                let size = (frame.payload.len() as u32).to_be_bytes();
                match frame.kind {
                    kind::STDOUT => { out.extend(frame.payload); self.send(kind::CREDIT, id, &size) }
                    kind::STDERR => { err.extend(frame.payload); self.send(kind::CREDIT, id, &size) }
                    kind::EXIT | kind::FAILED => return (out, err, frame),
                    _ => {}
                }
            }
        }
    }

    #[test]
    fn separates_output_and_returns_the_exit_code() {
        let mut host = Host::new();
        host.send(kind::EXEC, 1, b"sh\0-c\0echo out; echo err >&2; exit 3\0");
        let (out, err, last) = host.finish(1);
        assert_eq!((out.as_slice(), err.as_slice()), (&b"out\n"[..], &b"err\n"[..]));
        assert_eq!((last.kind, last.payload), (kind::EXIT, vec![3]));
    }

    #[test]
    fn passes_input_and_keeps_empty_arguments() {
        let mut host = Host::new();
        host.send(kind::EXEC, 1, b"sh\0-c\0echo $#; cat\0sh\0\0a b\0");
        host.send(kind::STDIN, 1, b"hello");
        host.send(kind::STDIN, 1, b"");
        assert_eq!(host.finish(1).0, b"2\nhello");
    }

    #[test]
    fn reports_a_missing_program() {
        let mut host = Host::new();
        host.send(kind::EXEC, 1, b"no-such-program\0");
        let last = host.finish(1).2;
        assert_eq!((last.kind, last.payload[0]), (kind::FAILED, 127));
    }

    #[test]
    fn signals_the_whole_process_group() {
        let mut host = Host::new();
        host.send(kind::EXEC, 1, b"sh\0-c\0sleep 60 & echo ready; wait\0");
        while host.next().kind != kind::STDOUT {}
        host.send(kind::SIGNAL, 1, &[libc::SIGTERM as u8]);
        assert_eq!(host.finish(1).2.payload, [128 + libc::SIGTERM as u8]);
    }

    #[test]
    fn a_paused_command_does_not_block_others() {
        let mut host = Host::new();
        // Nobody returns credit for command 1, so it pauses after WINDOW bytes.
        host.send(kind::EXEC, 1, b"yes\0");
        host.send(kind::EXEC, 2, b"echo\0two\0");
        assert_eq!(host.finish(2).0, b"two\n");
        host.send(kind::SIGNAL, 1, &[libc::SIGKILL as u8]);
    }
}
