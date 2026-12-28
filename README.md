# Klokast bootstrap ISO

This repository builds the ISO that starts a new
[Klokast](https://github.com/klokast/klokast-box) box. A blank mini PC boots it
from a USB stick or a remote KVM. The ISO runs Debian in RAM, joins the Tailnet
of the family, and waits for the Klokast controller, which then installs the
permanent Alpine and Xen system.

It is a developer tool. A Klokast deployment does not contain it and does not
need it: the deployment uses only the finished ISO. It is not a Klokast
connector, because the base trusts this ISO: what the ISO runs has full control
of the new box.

## Status

- The build script comes from `klokast-box`, where it built the ISO of
  2026-05-05 (`releases/`). It has changed since then, and it has not run since
  its build host was removed. Expect to correct it at the next build.
- There is no public release of an ISO now.
- The build uses the network, and it trusts the Tailscale package key that it
  downloads. The next version has two steps: `fetch` records the SHA-512 of
  each input, and `build` uses only these inputs, without a network.

## Build

Use a disposable amd64 machine with Debian 13 (trixie), for example a VPS that
you delete after the build. `kk vps create` of `klokast-box` makes one with the
packages below; see
[disposable machines](https://github.com/klokast/klokast-box/blob/main/klokast-dev/README.md#disposable-machines).
The build runs many package scripts as root. Put no credential on this machine:
the build needs none.

```sh
apt-get install -y --no-install-recommends ca-certificates curl git golang-go live-build xorriso
./build-bootstrap-iso.sh
```

The result is in `output/`:

```text
klokast-bootstrap-debian-trixie-amd64.iso
klokast-bootstrap-debian-trixie-amd64.iso.sha512
```

`./build-bootstrap-iso.sh --help` shows the options. In a container, `live-build`
needs a privileged one, because it mounts file systems in its chroot.

## What the ISO does

1. It selects a network interface and gets an address with DHCP.
2. It publishes this address with mDNS as `kk.local` and `klokast.local`.
3. It serves the onboarding portal (`portal/`) on `http://kk.local/`.
4. The human enters the box name and a Tailscale key (`tskey-auth-*`) that can
   give `tag:bootstrap`. The portal runs `tailscale up --ssh` with the host name
   `BOX-bootstrap` and this tag. If Tailscale gives another name because this
   name exists, the portal asks for another box name.
5. The controller connects with Tailscale SSH as `root` and starts the
   installation. Python and the disk tools are in the ISO.

The key stays in the RAM of the new box. The ISO is generic: it must not contain
a box name, a Tailscale key, another secret, Xen, or a VM image.

The ISO uses Debian although the installed system is Alpine. Debian boots more
reliably on a mini PC whose SSD is not empty, and the temporary system cannot be
confused with the final one.

## Test

```sh
cd portal && go vet ./... && go test ./...
```

A new ISO is good when a mini PC, with an empty SSD and with a used SSD:

1. boots to a console login, with keyboard, SSD and network;
2. serves the portal and joins the Tailnet as `BOX-bootstrap`;
3. completes the Klokast playbooks `10-bootstrap-access.yml` to
   `14-bootstrap-reboot-into-diskless.yml`.

## Release

A person with write access to this repository publishes a release from their own
computer, with the [GitHub CLI](https://cli.github.com/). Commit the manifest
before the release:

```sh
tag=bootstrap-iso-debian-YYYY-MM-DD
./release-bootstrap-iso.sh --tag "$tag" --manifest-out "releases/$tag.json" --dry-run
git add "releases/$tag.json" && git commit -m "Release $tag" && git push
./release-bootstrap-iso.sh --tag "$tag"
```

The command checks the SHA-512, searches the uncompressed parts of the ISO for
secrets, creates the tag and the GitHub Release, then downloads the ISO and
checks it again. Never commit an ISO.

`releases/` has the record of each ISO. The record of 2026-05-05 also names an
Alpine seed archive. Nothing used it, and this repository does not build it:
the Klokast installation downloads the Alpine ISO and checks its pinned SHA-512.
