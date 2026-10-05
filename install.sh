#!/bin/sh

set -e

echo "=========================================="
echo "    Linux Shell Share (LSS) Installer     "
echo "=========================================="

# 1. Projeyi Derle
echo "[+] Compiling LSS..."
if command -v make >/dev/null 2>&1; then
    make clean >/dev/null 2>&1 || true
    make
else
    echo "[-] 'make' command not found. Compiling with gcc directly..."
    gcc -O2 lss.c -o lss -lpthread
fi

if [ ! -f "lss" ]; then
    echo "[-] Build failed! 'lss' binary not found."
    exit 1
fi

# 2. Hedef Dizini Belirle
INSTALL_DIR=""

if [ -n "$PREFIX" ] && [ -d "$PREFIX/bin" ]; then
    # Termux ortamı
    INSTALL_DIR="$PREFIX/bin"
elif [ "$(id -u)" -eq 0 ]; then
    # Root yetkisi varsa
    INSTALL_DIR="/usr/local/bin"
elif [ -d "$HOME/.local/bin" ] || mkdir -p "$HOME/.local/bin" 2>/dev/null; then
    # Kullanıcı bazlı kurulum
    INSTALL_DIR="$HOME/.local/bin"
else
    echo "[-] Cannot find a suitable installation directory."
    exit 1
fi

echo "[+] Installing binary to $INSTALL_DIR/lss..."
cp lss "$INSTALL_DIR/lss"
chmod +x "$INSTALL_DIR/lss"

# 3. PATH Kontrolü ve Shell Tespiti
case ":$PATH:" in
    *":$INSTALL_DIR:"*)
        echo "[+] $INSTALL_DIR is already in your PATH."
        ;;
    *)
        echo "[!] $INSTALL_DIR is not in your PATH. Updating shell configuration..."
        
        CURRENT_SHELL="$(basename "${SHELL:-sh}")"
        
        case "$CURRENT_SHELL" in
            bash)
                SHELL_RC="$HOME/.bashrc"
                [ -f "$HOME/.bash_profile" ] && SHELL_RC="$HOME/.bash_profile"
                echo "export PATH=\"$INSTALL_DIR:\$PATH\"" >> "$SHELL_RC"
                echo "[+] Added to $SHELL_RC"
                ;;
            zsh)
                SHELL_RC="${ZDOTDIR:-$HOME}/.zshrc"
                echo "export PATH=\"$INSTALL_DIR:\$PATH\"" >> "$SHELL_RC"
                echo "[+] Added to $SHELL_RC"
                ;;
            fish)
                FISH_CONF="$HOME/.config/fish/config.fish"
                mkdir -p "$HOME/.config/fish"
                echo "set -gx PATH $INSTALL_DIR \$PATH" >> "$FISH_CONF"
                echo "[+] Added to $FISH_CONF"
                ;;
            ksh|sh)
                SHELL_RC="$HOME/.profile"
                echo "export PATH=\"$INSTALL_DIR:\$PATH\"" >> "$SHELL_RC"
                echo "[+] Added to $SHELL_RC"
                ;;
            *)
                echo "[!] Unknown shell ($CURRENT_SHELL). Please manually add $INSTALL_DIR to your PATH."
                ;;
        esac
        ;;
esac

echo ""
echo "[+] Installation complete!"
echo "[+] You can now run 'lss' from any terminal."
echo "    (If the command is not recognized, restart your terminal or run: source ~/.bashrc / ~/.zshrc)"
