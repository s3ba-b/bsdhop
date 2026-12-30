# Protocol

The same frames are used in two places: on the serial port between macOS and the agent, and on the Unix socket between `bsdhop <command>` and `bsdhop start`.

| Field | Size | Meaning |
| --- | --- | --- |
| Magic | 2 bytes | `B5 DB`. After lost or foreign bytes, the receiver looks for the next magic |
| Kind | 1 byte | See below |
| Id | 4 bytes, big-endian | Which command or connection the frame belongs to; 0 if none. Always 0 on the socket, where one connection is one command |
| Length | 4 bytes, big-endian | Size of the payload, at most 65536 |
| Payload | Length bytes | Depends on the kind |

| Kind | Name | Direction | Payload |
| --- | --- | --- | --- |
| 01 | exec | to agent | The program and its arguments, each followed by a zero byte; at most 16384 bytes |
| 02 | stdin | to agent | Input for the command; empty means end of input |
| 03 | signal | to agent | Signal number, 1 byte. Sent to the command's process group |
| 04 | credit | both | Number of bytes consumed, 4 bytes |
| 05 | ping | to agent | Empty |
| 06 | shutdown | to agent, or from `bsdhop stop` to `bsdhop start` | Empty. The connection of `bsdhop stop` ends when the machine has stopped |
| 07 | connect | to agent | TCP port in FreeBSD, 2 bytes, big-endian |
| 08 | status | from `bsdhop status` to `bsdhop start` | Empty. The answer is `stdout` with text for people, then `exit` |
| 09 | terminal | to agent | Rows and columns, 2 bytes each, big-endian; then the type of the terminal (`TERM`), the program and its arguments, each followed by a zero byte |
| 0A | resize | to agent | New number of rows and columns, 2 bytes each, big-endian |
| 0B | forward | from `bsdhop forward` to `bsdhop start` | Text: `add` or `remove`, a space, and a port, two ports as in `8080:80`, or `auto`. With `add`, `lan:` before a port opens it to the local network. Empty only asks for the list. The answer is like that of `status`, or `failed` |
| 0C | use | both, between `bsdhop <command>` and `bsdhop start` | Sent before a command, empty. The answer is 1 byte: 1 if the command can follow, 0 if the machine is stopping because nobody used it. The connection then ends when the machine has stopped |
| 0D | suspend | from `bsdhop suspend` to `bsdhop start` | Empty. The connection ends when the machine is suspended. If that is not possible, the answer is `failed`, and the machine goes on |
| 11 | hello | from agent | Protocol version, 1 byte. Sent when the agent starts |
| 12 | pong | from agent | Protocol version, 1 byte |
| 13 | stdout | from agent | Output of the command |
| 14 | stderr | from agent | Error output of the command |
| 15 | exit | from agent | Exit code, 1 byte; 128 + signal number if a signal ended the command |
| 16 | failed | from agent | Exit code, 1 byte, then a message. The command did not start or was lost |
| 18 | received | from agent | Size of the frame just read, 4 bytes. Not sent for ping |

The protocol version is 3. Version 2 had no `terminal` and `resize`, and version 1 had no `connect`.

## The serial port

The agent uses the fourth serial port, `/dev/ttyV3.0`. FreeBSD writes its kernel messages to every serial port that it takes as a console, and that would damage the frames. It has room for 4 consoles: one is taken by the debugger gdb, one by the first port, and two by ports that lead nowhere. The agent's port is therefore never a console. The agent checks this and does not start otherwise.

## Terminals

`terminal` starts a command in a pseudo-terminal: a terminal made by software, which programs use like a real one. It uses the same frames as `exec`, with these differences:

- `stdin` carries keys. Ctrl-C is the byte 03, and the terminal in FreeBSD turns it into a signal.
- `stdout` carries everything the command prints. There is no `stderr`, because a terminal has only one output.
- `signal` with SIGHUP, sent when the window is closed, ends the session and its programs.

## Connections

`connect` opens a TCP connection from the agent to a server on 127.0.0.1 (or ::1) in FreeBSD. It uses the same frames as a command:

- `stdin` carries data to the server. An empty frame means that the client sends nothing more.
- `stdout` carries data from the server. An empty frame means that the server sends nothing more.
- `signal` with any number closes the connection at once.
- `exit` comes when both directions have ended, and `failed` when there is no connection.

## Flow control

Without limits, a fast sender would lose data or fill the memory of the receiver.

- **Each command or connection:** at most 65536 bytes of input and 65536 bytes of output may be waiting. The receiver reports consumed bytes with `credit`. A command whose output nobody reads is paused, and other commands keep working.
- **The serial port, towards FreeBSD:** a FreeBSD terminal device drops input when its buffer is full. The size of the buffer depends on the speed of the port, although a virtio port has no real speed: 1920 bytes by default, and 23040 bytes at 115200 baud, which the agent sets. Higher speeds are reduced to 115200. `pstat -t` shows the size in the column INQ. macOS therefore keeps at most 16384 bytes on the way and waits for `received`.
