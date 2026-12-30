# Files

There are two ways to move files between macOS and FreeBSD: a shared directory, and copying.

## Sharing a directory

FreeBSD has no virtiofs driver yet. bsdhop installs one made from code that is still under review, plus a fix from this repository. If you build bsdhop yourself, see [building.md](building.md).

Start the machine with a directory. It appears in FreeBSD as `/mnt/mac`:

```sh
bsdhop start --share ~/bsd-files
```

The option can be repeated. With several directories, each is in `/mnt/mac` under its own name, here `/mnt/mac/code` and `/mnt/mac/data`:

```sh
bsdhop start --share ~/code --share ~/data
```

`bsdhop status` shows where each directory is. To add one, stop the machine and start it with all of them.

FreeBSD can change and delete everything in this directory, and the driver is experimental. Use a separate directory with copies of files, not your home directory. Turn FreeBSD off with `bsdhop stop`.

## Copying files

For a few files, you do not need a shared directory. A place in a system is `<name>:<path>`, or `:<path>` in the default one:

```sh
bsdhop copy report.pdf test:
bsdhop copy test:/var/log/messages .
bsdhop copy -u root nginx.conf test:/usr/local/etc/nginx/
```

- A path in a system that does not start with `/` begins in the home directory.
- If the target is an existing directory, the copy goes inside. An existing file is replaced, but an existing directory is not.
- Directories are copied with everything in them.
- If a copy is interrupted, the target stays as it was. The files that have arrived are beside it, in a directory named `.bsdhop-copy` with a random ending. You can delete it.
