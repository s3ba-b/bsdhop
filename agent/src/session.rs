//! Runs commands and opens connections for the host, and passes their data.

use std::collections::HashMap;
use std::ffi::OsString;
use std::fs::File;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, Ipv6Addr, Shutdown, SocketAddr, TcpStream};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::ffi::OsStringExt;
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;

use crate::frame::{Decoder, Frame, HEADER, VERSION, WINDOW, encode, kind, number};

const PATH: &str = "/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin";

type Output = Arc<Mutex<Box<dyn Write + Send>>>;
type Running = Arc<Mutex<HashMap<u32, Handle>>>;

/// What the session needs to reach a running command or an open connection.
struct Handle {
    target: Target,
    input: Sender<Vec<u8>>,
    credit: Arc<Credit>,
}

enum Target {
    ProcessGroup(libc::pid_t),
    /// A command in a pseudo-terminal, and our side of the terminal.
    Terminal(libc::pid_t, File),
    /// None until the connection is made.
    Connection(Option<TcpStream>),
}

/// The sending direction of a connection. Dropping it tells the server that no
/// more data will come, and the other direction stays open.
struct SendHalf(TcpStream);

impl Write for SendHalf {
    fn write(&mut self, data: &[u8]) -> io::Result<usize> {
        self.0.write(data)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.0.flush()
    }
}

impl Drop for SendHalf {
    fn drop(&mut self) {
        let _ = self.0.shutdown(Shutdown::Write);
    }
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
                kind::TERMINAL => start_terminal(frame, &output, &running)?,
                kind::CONNECT => connect(frame, &output, &running),
                kind::SHUTDOWN => shut_down()?,
                _ => pass_on(frame, &running),
            }
        }
    }
}

/// Handles a frame for a command or connection that already exists.
fn pass_on(frame: Frame, running: &Running) {
    let mut running = running.lock().unwrap();
    // It may have just ended.
    let Some(handle) = running.get(&frame.id) else {
        return;
    };
    match frame.kind {
        kind::STDIN => drop(handle.input.send(frame.payload)),
        kind::RESIZE => {
            if let (Target::Terminal(_, terminal), Some(size)) =
                (&handle.target, window_size(&frame.payload))
            {
                // The kernel tells the program in the terminal with SIGWINCH.
                // SAFETY: the pointer is valid during the call.
                unsafe { libc::ioctl(terminal.as_raw_fd(), libc::TIOCSWINSZ, &size) };
            }
        }
        kind::CREDIT => handle
            .credit
            .add(number(&frame.payload, 0).unwrap_or(0) as usize),
        kind::SIGNAL => match &handle.target {
            Target::ProcessGroup(group) | Target::Terminal(group, _) => {
                if let Some(&signal) = frame.payload.first() {
                    // SAFETY: killpg has no memory effects. The process is not
                    // reaped before it leaves `running`, so the id is still its own.
                    unsafe { libc::killpg(*group, signal.into()) };
                }
            }
            Target::Connection(stream) => {
                if let Some(stream) = stream {
                    reset_on_close(stream);
                    let _ = stream.shutdown(Shutdown::Both);
                }
                // The receiving thread may be waiting for credit. Wake it, so that
                // it sees the end and the connection is really closed.
                handle.credit.add(1);
                // This also ends the input, even if the connection is not made yet.
                running.remove(&frame.id);
            }
        },
        _ => {}
    }
}

/// Makes closing the connection tell the server at once. A normal close does not
/// reach a server that is waiting for room to send more data.
fn reset_on_close(stream: &TcpStream) {
    let option = libc::linger {
        l_onoff: 1,
        l_linger: 0,
    };
    // SAFETY: the pointer and size describe `option`, which outlives the call.
    unsafe {
        libc::setsockopt(
            stream.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_LINGER,
            (&raw const option).cast(),
            size_of_val(&option) as libc::socklen_t,
        );
    }
}

fn start(frame: Frame, output: &Output, running: &Running) -> io::Result<()> {
    let id = frame.id;
    let mut child = match spawn(&frame.payload) {
        Ok(child) => child,
        Err(error) => return send(output, kind::FAILED, id, &error),
    };

    let (receiver, credit) = register(id, Target::ProcessGroup(child.id() as libc::pid_t), running);

    let stdin = child.stdin.take().unwrap();
    let to_host = output.clone();
    thread::spawn(move || feed(stdin, &receiver, id, &to_host));

    let stdout = forward(
        child.stdout.take().unwrap(),
        kind::STDOUT,
        id,
        output,
        &credit,
    );
    let stderr = forward(
        child.stderr.take().unwrap(),
        kind::STDERR,
        id,
        output,
        &credit,
    );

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

/// Starts a command in a new pseudo-terminal, which programs use like a real one.
fn start_terminal(frame: Frame, output: &Output, running: &Running) -> io::Result<()> {
    let id = frame.id;
    let (child, [terminal, sending, receiving]) = match spawn_terminal(&frame.payload) {
        Ok(result) => result,
        Err(error) => return send(output, kind::FAILED, id, &error),
    };
    let target = Target::Terminal(child.id() as libc::pid_t, terminal);
    let (receiver, credit) = register(id, target, running);

    let to_host = output.clone();
    thread::spawn(move || feed(sending, &receiver, id, &to_host));
    let (output, running) = (output.clone(), running.clone());
    thread::spawn(move || {
        // The output ends when the command does, because the kernel then takes
        // the terminal away from all programs that still use it.
        let _ = forward(receiving, kind::STDOUT, id, &output, &credit).join();
        let code = finish(child, id, &running);
        let _ = send(&output, kind::EXIT, id, &[code]);
    });
    Ok(())
}

fn register(id: u32, target: Target, running: &Running) -> (Receiver<Vec<u8>>, Arc<Credit>) {
    let credit = Arc::new(Credit {
        available: Mutex::new(WINDOW),
        changed: Condvar::new(),
    });
    let (input, receiver) = channel();
    running.lock().unwrap().insert(
        id,
        Handle {
            target,
            input,
            credit: credit.clone(),
        },
    );
    (receiver, credit)
}

/// Connects to a server in FreeBSD and passes data in both directions.
fn connect(frame: Frame, output: &Output, running: &Running) {
    let id = frame.id;
    let &[high, low] = frame.payload.as_slice() else {
        return;
    };
    let port = u16::from_be_bytes([high, low]);
    // Data may follow before the connection is made, so it needs a place now.
    let (receiver, credit) = register(id, Target::Connection(None), running);
    let (output, running) = (output.clone(), running.clone());

    thread::spawn(move || {
        let addresses = [
            SocketAddr::from((Ipv4Addr::LOCALHOST, port)),
            (Ipv6Addr::LOCALHOST, port).into(),
        ];
        let halves = TcpStream::connect(&addresses[..]).and_then(|stream| {
            stream.set_nodelay(true)?;
            Ok((SendHalf(stream.try_clone()?), stream.try_clone()?, stream))
        });
        let (sending, receiving, stream) = match halves {
            Ok(halves) => halves,
            Err(error) => {
                running.lock().unwrap().remove(&id);
                let mut payload = vec![1];
                payload.extend(error.to_string().bytes());
                let _ = send(&output, kind::FAILED, id, &payload);
                return;
            }
        };
        match running.lock().unwrap().get_mut(&id) {
            Some(handle) => handle.target = Target::Connection(Some(stream)),
            // The host has given up in the meantime.
            None => return,
        }

        let to_host = output.clone();
        let sender = thread::spawn(move || feed(sending, &receiver, id, &to_host));
        let _ = forward(receiving, kind::STDOUT, id, &output, &credit).join();
        // An empty frame: the server sends nothing more, but may still receive.
        let _ = send(&output, kind::STDOUT, id, &[]);
        let _ = sender.join();
        running.lock().unwrap().remove(&id);
        let _ = send(&output, kind::EXIT, id, &[0]);
    });
}

/// Reads the number of rows and columns, 2 bytes each.
fn window_size(payload: &[u8]) -> Option<libc::winsize> {
    let &[a, b, c, d] = payload.get(..4)? else {
        return None;
    };
    Some(libc::winsize {
        ws_row: u16::from_be_bytes([a, b]),
        ws_col: u16::from_be_bytes([c, d]),
        ws_xpixel: 0,
        ws_ypixel: 0,
    })
}

/// The payload of a `failed` frame.
fn failure(program: &str, error: &io::Error) -> Vec<u8> {
    let code = if error.kind() == io::ErrorKind::NotFound {
        127
    } else {
        126
    };
    let mut payload = vec![code];
    payload.extend(format!("{program}: {error}").bytes());
    payload
}

fn spawn(payload: &[u8]) -> Result<Child, Vec<u8>> {
    let (program, mut command) = command(payload);
    command
        .process_group(0)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|error| failure(&program, &error))
}

/// Returns the command and our side of its terminal three times: to change its
/// size, to send and to receive.
fn spawn_terminal(payload: &[u8]) -> Result<(Child, [File; 3]), Vec<u8>> {
    let invalid = || failure("terminal", &io::ErrorKind::InvalidInput.into());
    let size = window_size(payload).ok_or_else(invalid)?;
    // The type of the terminal comes before the command.
    let rest = &payload[4..];
    let end = rest
        .iter()
        .position(|&byte| byte == 0)
        .ok_or_else(invalid)?;
    let (program, mut command) = command(&rest[end + 1..]);
    command.env("TERM", OsString::from_vec(rest[..end].to_vec()));

    let mut start = || {
        let (terminal, programs_side) = open_terminal(size)?;
        // Before the command starts, so that an error does not leave it running.
        let ours = [terminal.try_clone()?, terminal.try_clone()?, terminal];
        command
            .stdin(programs_side.try_clone()?)
            .stdout(programs_side.try_clone()?)
            .stderr(programs_side);
        // SAFETY: both functions may be called between fork and exec.
        unsafe {
            command.pre_exec(|| {
                // Ctrl-C and similar work only in the controlling terminal of a session.
                if libc::setsid() == -1 || libc::ioctl(0, libc::TIOCSCTTY as _, 0) == -1 {
                    return Err(io::Error::last_os_error());
                }
                Ok(())
            });
        }
        // `command` keeps the program's side open until this function returns.
        Ok((command.spawn()?, ours))
    };
    start().map_err(|error| failure(&program, &error))
}

fn open_terminal(mut size: libc::winsize) -> io::Result<(File, OwnedFd)> {
    let (mut ours, mut programs) = (-1, -1);
    // SAFETY: the pointers are valid during the call, and after success both
    // descriptors are open and belong to nobody else.
    unsafe {
        let no_name = std::ptr::null_mut();
        let settings = std::ptr::null_mut();
        if libc::openpty(&mut ours, &mut programs, no_name, settings, &mut size) == -1 {
            return Err(io::Error::last_os_error());
        }
        // Other commands must not keep this terminal open.
        libc::fcntl(ours, libc::F_SETFD, libc::FD_CLOEXEC);
        libc::fcntl(programs, libc::F_SETFD, libc::FD_CLOEXEC);
        Ok((File::from_raw_fd(ours), OwnedFd::from_raw_fd(programs)))
    }
}

/// Returns the name of the program and the command that starts it.
fn command(payload: &[u8]) -> (String, Command) {
    let payload = payload.strip_suffix(b"\0").unwrap_or(payload);
    let mut words = payload
        .split(|&byte| byte == 0)
        .map(|word| OsString::from_vec(word.to_vec()));
    let program = words.next().unwrap_or_default();
    let mut command = Command::new(&program);
    command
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
        .current_dir("/");
    (program.to_string_lossy().into_owned(), command)
}

/// Writes the host's input to `target` and reports how much was consumed.
/// Drops `target` at the end of the input, which closes it.
fn feed(target: impl Write, receiver: &Receiver<Vec<u8>>, id: u32, output: &Output) {
    let mut target = Some(target);
    for data in receiver {
        if data.is_empty() {
            return;
        }
        // The other side may stop reading its input. The rest is then dropped.
        if target
            .as_mut()
            .is_some_and(|target| target.write_all(&data).is_err())
        {
            target = None;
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
        libc::waitid(
            libc::P_PID,
            child.id() as _,
            &mut info,
            libc::WEXITED | libc::WNOWAIT,
        );
    }
    running.lock().unwrap().remove(&id);
    match child.wait() {
        Ok(status) => status
            .code()
            .unwrap_or_else(|| 128 + status.signal().unwrap_or(0)) as u8,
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
            stream
                .set_read_timeout(Some(Duration::from_secs(10)))
                .unwrap();
            let output = agent.try_clone().unwrap();
            thread::spawn(move || serve(agent, output, || Ok(())));
            let mut host = Host {
                stream,
                decoder: Decoder::default(),
            };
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
                    kind::STDOUT => {
                        out.extend(frame.payload);
                        self.send(kind::CREDIT, id, &size)
                    }
                    kind::STDERR => {
                        err.extend(frame.payload);
                        self.send(kind::CREDIT, id, &size)
                    }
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
        assert_eq!(
            (out.as_slice(), err.as_slice()),
            (&b"out\n"[..], &b"err\n"[..])
        );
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

    const SIZE: &[u8] = &[0, 30, 0, 100];

    #[test]
    fn terminal_has_a_size_a_type_and_an_exit_code() {
        let mut host = Host::new();
        host.send(
            kind::TERMINAL,
            1,
            &[
                SIZE,
                b"xterm\0sh\0-c\0test -t 0 && stty size && echo $TERM; exit 3\0",
            ]
            .concat(),
        );
        let (out, _, last) = host.finish(1);
        assert_eq!(
            (out.as_slice(), last.payload),
            (&b"30 100\r\nxterm\r\n"[..], vec![3])
        );
    }

    #[test]
    fn terminal_passes_ctrl_c_and_a_new_size() {
        let mut host = Host::new();
        host.send(kind::TERMINAL, 1,
            &[SIZE, b"xterm\0sh\0-c\0trap 'stty size; exit 5' INT; echo ready; while :; do sleep 1; done\0"].concat());
        while host.next().kind != kind::STDOUT {}
        host.send(kind::RESIZE, 1, &[0, 40, 0, 120]);
        host.send(kind::STDIN, 1, b"\x03");
        let (out, _, last) = host.finish(1);
        assert!(
            out.ends_with(b"40 120\r\n"),
            "{}",
            String::from_utf8_lossy(&out)
        );
        assert_eq!(last.payload, [5]);
    }

    /// Starts a server for one connection and returns its port.
    fn server(handler: impl FnOnce(TcpStream) + Send + 'static) -> [u8; 2] {
        let listener = std::net::TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        thread::spawn(move || handler(listener.accept().unwrap().0));
        port.to_be_bytes()
    }

    #[test]
    fn connection_answers_after_the_end_of_input() {
        let port = server(|mut stream| {
            let mut data = Vec::new();
            stream.read_to_end(&mut data).unwrap();
            data.reverse();
            stream.write_all(&data).unwrap();
        });
        let mut host = Host::new();
        host.send(kind::CONNECT, 1, &port);
        host.send(kind::STDIN, 1, b"abc");
        host.send(kind::STDIN, 1, b"");
        let (out, _, last) = host.finish(1);
        assert_eq!((out.as_slice(), last.kind), (&b"cba"[..], kind::EXIT));
    }

    #[test]
    fn connection_can_be_cancelled() {
        let (sender, closed) = channel();
        let port = server(move |mut stream| {
            stream.write_all(b"hi").unwrap();
            let _ = stream.read(&mut [0]);
            sender.send(()).unwrap();
        });
        let mut host = Host::new();
        host.send(kind::CONNECT, 1, &port);
        while host.next().kind != kind::STDOUT {}
        host.send(kind::SIGNAL, 1, &[1]);
        closed.recv_timeout(Duration::from_secs(5)).unwrap();
    }

    #[test]
    fn reports_a_port_without_a_server() {
        let listener = std::net::TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        drop(listener);
        let mut host = Host::new();
        host.send(kind::CONNECT, 1, &port.to_be_bytes());
        assert_eq!(host.finish(1).2.kind, kind::FAILED);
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
