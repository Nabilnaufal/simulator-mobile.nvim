# simulator-mobile.nvim

<p align="center">
  <img src="https://upload.wikimedia.org/wikipedia/commons/4/4f/Neovim-logo.svg" alt="Neovim" width="180">
</p>

<p align="center">
  A lightweight, aesthetic Neovim plugin to manage and launch Android Virtual Devices (AVD) directly from your editor without lag.
</p>

<p align="center">
  <a href="https://neovim.io/"><img alt="Neovim" src="https://img.shields.io/badge/Editor-Neovim-57A143?style=for-the-badge&logo=neovim&logoColor=white"></a>
  <a href="https://nvchad.com/"><img alt="NvChad" src="https://img.shields.io/badge/Framework-NvChad-00A3FF?style=for-the-badge&logo=neovim&logoColor=white"></a>
  <a href="https://www.lua.org/"><img alt="Lua" src="https://img.shields.io/badge/Language-Lua-2C2D72?style=for-the-badge&logo=lua&logoColor=white"></a>
  <a href="https://archlinux.org/"><img alt="Linux" src="https://img.shields.io/badge/OS-Linux-1793D1?style=for-the-badge&logo=archlinux&logoColor=white"></a>
  <a href="https://sw.kovidgoyal.net/kitty/"><img alt="Kitty Terminal" src="https://img.shields.io/badge/Terminal-Kitty-111111?style=for-the-badge&logo=gnometerminal&logoColor=white"></a>
  <a href="https://developer.android.com/"><img alt="Android SDK" src="https://img.shields.io/badge/Platform-Android_SDK-3DDC84?style=for-the-badge&logo=android&logoColor=white"></a>
  <a href="https://www.nerdfonts.com/"><img alt="Nerd Fonts" src="https://img.shields.io/badge/Icons-Nerd_Fonts-0F172A?style=for-the-badge&logo=fontawesome&logoColor=white"></a>
</p>

---

## Overview

`simulator-mobile.nvim` is a Neovim plugin built for mobile application developers (React Native, Flutter, Android Native). It provides a sleek floating window UI to detect, launch, stop, and monitor Android Virtual Devices (AVD) without opening Android Studio.

Optimized specifically for Linux environments using host GPU acceleration and clean boot memory management, ensuring your emulators run smoothly and lag-free.

---

## Features

- **Automatic AVD Detection**: Automatically scans and lists all configured Android Virtual Devices on your system.
- **Physical Device Detection**: Lists Android phones connected through USB/ADB alongside your AVDs.
- **Device Mirroring**: Press `Enter` on a connected phone to open its screen in a `scrcpy` window.
- **Lag-Free Clean Launch**: Runs emulators using KVM hardware acceleration & host GPU without snapshot I/O overhead.
- **Asynchronous Status Detection**: Non-blocking real-time device boot tracking via `sys.boot_completed`.
- **Minimalist & Aesthetic UI**: Floating window canvas with custom syntax highlights and Nerd Font icons.
- **Blazing Fast**: Written entirely in native Lua using Neovim APIs with zero heavy dependencies.

---

## Screenshots

<p align="center">
  <img src="./assets/controller-simulator.jpeg" alt="UI Controller Canvas" width="750">
  <br>
  <em>Floating UI Canvas in Neovim for Android Emulator control</em>
</p>

<br>

<p align="center">
  <img src="./assets/simulator1.jpeg" alt="Running Android Emulator" width="450">
  <br>
  <em>Android Emulator running smoothly on Linux</em>
</p>

<br>

<p align="center">
  <img src="./assets/cmd.jpeg" alt="Command Palette" width="750">
  <br>
  <em>Executing :SimulatorMobile in Neovim</em>
</p>

---

## Requirements & Setup

Before using this plugin, ensure your system satisfies the following requirements:

### 1. Android SDK Environment
Make sure Android SDK is installed (typically located at `~/Android/Sdk` or configured via `$ANDROID_HOME` / `$ANDROID_SDK_ROOT`).

Required binary paths:
- **`emulator`** (`~/Android/Sdk/emulator/emulator`)
- **`platform-tools` / `adb`** (`~/Android/Sdk/platform-tools/adb`)
- **`cmdline-tools`** (for `sdkmanager` & `avdmanager`)
- **`scrcpy`** (required for mirroring a physical Android device)

### 2. Android System Image & AVD Setup
Ensure you have created at least one Android Virtual Device (AVD).

To create a new AVD via terminal:

```bash
# 1. Download System Image (Example: Android 36 / API 36 Google APIs x86_64)
sdkmanager "system-images;android-36;google_apis;x86_64"

# 2. Create a new AVD
avdmanager create avd -n Pixel_7_API_36 -k "system-images;android-36;google_apis;x86_64" --device "pixel_7"
```

Alternatively, create an AVD using Android Studio's Device Manager.

### 3. KVM Hardware Acceleration (Linux)
To ensure optimal performance, enable KVM hardware acceleration:

```bash
# Verify KVM support
kvm-ok

# Add current user to kvm group (if not already added)
sudo usermod -aG kvm $USER
```

### 4. Nerd Fonts
Use a [Nerd Font](https://www.nerdfonts.com/) in your terminal emulator (e.g., Kitty, Alacritty, WezTerm) for proper icon rendering.

---

## Tech Stack

| Technology | Purpose | Link |
| --- | --- | --- |
| Neovim | Core Editor (v0.8+) | [Website](https://neovim.io/) |
| NvChad | Configuration Framework | [nvchad.com](https://nvchad.com/) |
| Lua | Core Plugin Language | [lua.org](https://www.lua.org/) |
| Android SDK | Emulator & ADB binaries | [Android Developer](https://developer.android.com/) |
| Kitty | Recommended Terminal | [Kitty Terminal](https://sw.kovidgoyal.net/kitty/) |
| Nerd Fonts | Icon rendering | [Nerd Fonts](https://www.nerdfonts.com/) |

---

## Installation

### Using `lazy.nvim`

Add the plugin to your `lazy.nvim` specification (e.g., `lua/plugins/simulator.lua`):

```lua
return {
  {
    "nabil-udah-kenyang/simulator-mobile.nvim",
    cmd = { "SimulatorMobile", "MobileSimulator" },
    config = function()
      require("simulator-mobile").setup()
    end,
  },
}
```

For local development:

```lua
return {
  {
    "nabil-udah-kenyang/simulator-mobile.nvim",
    dir = "~/Documents/simulator-mobile.nvim",
    lazy = false,
    config = function()
      require("simulator-mobile").setup()
    end,
  },
}
```

---

## Usage & Commands

Run either command in Neovim to launch the UI canvas:

```vim
:SimulatorMobile
```

Or using the alias:

```vim
:MobileSimulator
```

### UI Navigation & Controls

| Keybinding | Action |
| --- | --- |
| `j` / `k` or `↓` / `↑` | Navigate selection in device list |
| `Enter` / `s` | Start Emulator (Smooth clean boot) |
| `Enter` / `s` on a USB device | Open device screen using `scrcpy` |
| `x` | Stop active Emulator instance |
| `x` on a USB device | Close its `scrcpy` mirror window |
| `r` | Refresh device status |
| `q` / `<Esc>` | Close UI window |

---

## Project Structure

```text
simulator-mobile.nvim/
|-- assets/                 # Documentation screenshots
|   |-- cmd.jpeg
|   |-- controller-simulator.jpeg
|   `-- simulator1.jpeg
|-- lua/
|   `-- simulator-mobile/
|       |-- init.lua        # Plugin entry point
|       |-- sdk.lua         # SDK, AVD, and ADB detection
|       |-- adb.lua         # Emulator process & ADB handlers
|       `-- ui.lua          # Floating window UI & highlights
|-- plugin/
|   `-- simulator-mobile.lua # Commands registration (:SimulatorMobile)
`-- README.md
```

---

## License

[MIT](./LICENSE) &copy; Nabil
