CC ?= gcc
CFLAGS ?= -Wall -Wextra -O2
LIBS = -lpthread
TARGET = lss
SRC = lss.c
OBJ = $(SRC:.c=.o)

# Kurulum dizinini ortam değişkenlerine göre otomatik belirle
ifneq ($(PREFIX),)
    # Termux veya özel PREFIX tanımlanmışsa
    INSTALL_DIR = $(PREFIX)/bin
else ifeq ($(shell id -u), 0)
    # Root yetkisi varsa sistem geneli
    INSTALL_DIR = /usr/local/bin
else
    # Normal kullanıcı için local bin
    INSTALL_DIR = $(HOME)/.local/bin
endif

all: $(TARGET)

$(TARGET): $(OBJ)
	$(CC) $(CFLAGS) $(OBJ) -o $(TARGET) $(LIBS)

%.o: %.c lss.h
	$(CC) $(CFLAGS) -c $< -o $@

install: $(TARGET)
	@echo "[+] Installing $(TARGET) to $(INSTALL_DIR)..."
	@mkdir -p $(INSTALL_DIR)
	@cp -f $(TARGET) $(INSTALL_DIR)/$(TARGET)
	@chmod +x $(INSTALL_DIR)/$(TARGET)
	@echo "[+] Installation complete! You can run '$(TARGET)' from anywhere."
	@echo "    (Note: Make sure $(INSTALL_DIR) is in your PATH)"

uninstall:
	@echo "[-] Removing $(TARGET) from $(INSTALL_DIR)..."
	@rm -f $(INSTALL_DIR)/$(TARGET)
	@echo "[-] Uninstalled successfully."

clean:
	rm -f $(OBJ) $(TARGET)

.PHONY: all install uninstall clean
