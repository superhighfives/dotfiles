---
title: Mac mini as a remote agent host with sandboxed work
status: Backlog
created: 2026-12-01
updated: 2026-12-01
---

# Mac mini as a remote agent host with sandboxed work

## Goal

Run coding-agent sessions on a Mac mini. Start and resume them from any device. Run the agent's work in sandboxes so it never touches the host filesystem. Let the host session talk to those sandboxes.

## Context

From a chat with Cory Wilkerson and Michael Dwan:

- **Cory's setup:** Claude Code runs in tmux on a Mac mini. Each device (phone and others) does an auth step once. After that, any device can start a new session, and the session runs on the mini. A small tool on the mini runs all work in Docker sandboxes. Cory has a short guide to send.
- **Michael's point:** Docker on macOS adds overhead, mostly on file I/O. He says a large Rust crate graph compiles about 30%+ slower in Docker, but about 1% slower in [tart](https://github.com/openai/tart). He uses tart for arm64 macOS work and sends amd64 Linux work to cloud servers.
- Cory accepts the Docker cost for now. He expects Docker to launch a sandboxes product soon.
- I already use tart, so the VM layer exists. The open work is remote session access and the link between the host session and the sandboxes.

## Approach

To be decided. Starting points:

- Get Cory's guide and copy the remote-session part (tmux, device auth, new sessions from any device).
- Compare two models:
  - The agent runs on the host and executes commands inside a tart VM over SSH or a similar channel.
  - The agent runs inside the VM, and the host only manages sessions.
- Keep the Linux/amd64 split in mind: local tart for macOS, cloud hosts for Linux.

## Tasks

- [ ] Get Cory's guide.
- [ ] Choose how the host session talks to tart VMs.
- [ ] Decide how source code gets into the VM (shared directory, clone, or sync) and test file I/O cost.
- [ ] Decide how credentials and secrets reach the sandbox without exposing the host.
- [ ] Set up remote access and auth for phone and other devices.

## Open questions

- Does the agent run on the host or inside the VM?
- One long-lived VM, or a fresh clone per session? What does a clone cost in time and disk?
- How do VM shared directories compare with a copy inside the VM for file I/O?
- How does remote access work: tmux over SSH, Tailscale, Cloudflare Tunnel, or a dedicated app?
- Is Docker's sandboxes product worth a look when it ships?
