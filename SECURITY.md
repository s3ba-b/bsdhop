# Security

## Reporting a problem

Do not open a public issue. Use the button "Report a vulnerability" on the "Security" page of this repository on GitHub. Only the author sees the report.

Give the version or commit, the steps to repeat the problem, and what an attacker could do. This is a project of one person, so there is no promised time for an answer or a fix. Only the newest version gets fixes.

## What to know before you use it

- bsdhop runs a development version of FreeBSD. The account `root` in the disk image has no password.
- Commands in a system run as an ordinary user, who can become `root` without a password. This protects against mistakes, not against an attacker.
- FreeBSD can change and delete everything in the directory given with `--share`.
- Every system can read and change the additional disks from `bsdhop disk`, as far as the permissions of the files allow. `root` in any system can change everything on them.
- The systems share a kernel, a network and the shared directory. Do not treat them as a safe place for programs you do not trust.
- A system with the GPU (`bsdhop gpu`) sends commands to a graphics library that runs on macOS with your rights. Give the GPU only to a system whose programs you trust, see [Security](docs/gpu.md#security).
- Ports opened with `--forward` are reachable only from this Mac. A port with `lan:` is reachable for everybody in the local network, and the server in FreeBSD sees these connections as local ones, from 127.0.0.1.
- With `forward auto`, programs in FreeBSD decide which ports open on this Mac. Use it only with programs you trust.

Problems in FreeBSD itself should be reported to the [FreeBSD Security Team](https://www.freebsd.org/security/).
