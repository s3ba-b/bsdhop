#!/bin/sh
# Install bsdhop, or update it, and prepare FreeBSD:
#   curl -fsSL https://raw.githubusercontent.com/s3ba-b/bsdhop/main/install.sh | sh
# To keep FreeBSD in another directory, end the command with:
#   | sh -s -- --directory <directory>
# It needs no administrator rights. bsdhop goes to ~/.local, and FreeBSD to
# ~/Library/Application Support/bsdhop.
set -eu

main() {
    from=${BSDHOP_RELEASE:-https://github.com/s3ba-b/bsdhop/releases/latest/download}
    prefix=${BSDHOP_PREFIX:-$HOME/.local}
    archive=bsdhop-macos-arm64.tar.gz

    [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] ||
        fail "bsdhop needs a Mac with Apple Silicon"
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || fail "bsdhop needs macOS 13 or later"

    mkdir -p "$prefix/bin" "$prefix/lib"
    # On the same drive as the target, so that the last step is a rename.
    work=$(mktemp -d "$prefix/lib/.bsdhop.XXXXXX")
    trap 'rm -rf "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    echo "downloading bsdhop"
    curl -fsSL -o "$work/$archive" "$from/$archive" || fail "cannot download $from/$archive"
    curl -fsSL -o "$work/$archive.sha256" "$from/$archive.sha256" || fail "cannot download the checksum"
    (cd "$work" && shasum -a 256 -c "$archive.sha256" >/dev/null) || fail "the download is damaged; try again"
    tar -xzf "$work/$archive" -C "$work"

    # Checked before anything changes, because the files in FreeBSD can be
    # updated only while the machine is stopped, and have to fit the program.
    if "$work/bsdhop/bin/bsdhop" status >/dev/null 2>&1; then
        fail "the machine is running, so nothing was changed; stop it with: bsdhop stop; then try again"
    fi
    if "$work/bsdhop/bin/bsdhop" status 2>/dev/null | grep -q '^state: *suspended'; then
        fail "the machine is suspended, so nothing was changed; stop it with: bsdhop stop; then try again"
    fi
    [ ! -e "$prefix/lib/bsdhop" ] || mv "$prefix/lib/bsdhop" "$work/old"
    mv "$work/bsdhop" "$prefix/lib/bsdhop"
    ln -sf ../lib/bsdhop/bin/bsdhop "$prefix/bin/bsdhop"
    echo "installed bsdhop in $prefix/bin"

    # A script that comes through a pipe must not read the pipe as its input.
    "$prefix/bin/bsdhop" setup "$@" </dev/null || {
        echo "bsdhop is installed, but FreeBSD is not ready. To try again: $prefix/bin/bsdhop setup" >&2
        exit 1
    }
    case :$PATH: in
    *:"$prefix/bin":*) ;;
    *)
        echo
        echo "Your shell does not look for programs in $prefix/bin yet. Run this, and open a new window:"
        echo "  echo 'export PATH=\"$prefix/bin:\$PATH\"' >>~/.zprofile" ;;
    esac
}

fail() {
    echo "install.sh: $*" >&2
    exit 1
}

# At the end, so that a script cut off during the download does nothing.
main "$@"
