# 🚀 LSS (Linux Shell Share)

**LSS** is a lightweight C utility designed to securely and quickly share terminal/shell access across a network with other devices on Linux systems.

---

## 🌟 Features

- ⚡ **Fast & Lightweight:** Written in C with zero external dependencies and minimal resource footprint.
- 🐚 **Shell-Agnostic:** Works seamlessly across all popular shells including `bash`, `zsh`, `fish`, `ksh`, and standard `sh`.
- 📱 **Termux & Linux Compatible:** Automatically detects standard Linux distributions (Debian, Ubuntu, Arch, etc.) as well as Android/Termux environments.
- 🔑 **Smart Installation Path:** Installs to `/usr/local/bin` if run with root privileges, or falls back to `~/.local/bin` / `$PREFIX/bin` for non-root / Termux setups.
- 🛠️ **Simple Build System:** Fully managed via `Makefile` with clean build, install, and uninstall targets.

---

## 📥 Installation

Clone the repository and build/install directly using `make`:

```bash
# Clone the repository
git clone [https://github.com/username/lss.git](https://github.com/username/lss.git)
cd lss

# Build and install
make
make install
