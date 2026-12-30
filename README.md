# mpv-hdr-dv-boost

Scene-aware PQ inverse tone mapping GLSL shader and Lua companion script for **mpv (`vo=gpu-next`)**, supporting **HDR10 / HDR10+ / HLG / Dolby Vision (Profile 5, 7, 8, 9)**.  
Designed and tuned for high-peak OLED displays (~1500–1600 nit) to deliver punchy highlights without washing out skin tones, saturated lights, or daylight skies.

基于 **mpv (`vo=gpu-next`)** 的场景感知 PQ 逆向色调映射着色器与 Lua 配套脚本，支持 **HDR10 / HDR10+ / HLG / 杜比视界（Profile 5/7/8/9）**。默认针对高亮度 OLED 显示器（1500–1600 nit）调校，在充分释放高光爆发力的同时，保护肤色、高饱和光源色彩与白天云层层次。

---

## Features / 核心特性

* **J-Shaped Spline Mapping / J 型样条曲线**：Keeps skin tones and mid-tones natural while selectively lifting specular highlights. / 稳住中亮段肤色与浅色衣物，防止人物过曝发漂，同时保留高光穿透力。
* **7-Second Peak-Hold Envelope / 7 秒峰值保持包络**：Fast rise (`0.15s`), flat hold (`7.0s`), slow fall (`4.0s`), with automatic reset on seek and freeze on pause. Prevents brightness pumping during shot/reverse-shot cuts and camera pans. / 快升、平托、慢落，拖拽进度条即时重置、暂停自动冻结，消除正反打切镜与摇镜头时的亮度呼吸感。
* **Chroma Soft-Shoulder / 高饱和保色软肩部**：Prevents red lights, neon signs, and flames from desaturating or clipping to white at peak luminance. / 防止高饱和红灯、霓虹与火焰在极高亮度下洗白或硬裁切。
* **Daylight Sky & Fire Detection / 白天大面积天空与火焰区分**：Keeps large diffuse daylight skies/clouds textured (~900–1200 nit) while allowing true specular highlights, sun reflections, and explosions to punch up to display peak. / 压稳大面积漫反射白空留出顶部余量，同时识别火焰/爆炸与强点光源，释放完整峰值。
* **Real-Time GPU HUD / 实时调试 HUD**：Toggleable overlay (`F7`) displaying live scene metrics and gain states. / 按 `F7` 开关实时状态显示。

---

## Requirements / 环境要求

* **mpv** with `libplacebo` (`vo=gpu-next`) enabled
* **Vulkan** or **D3D11** capable GPU
* HDR-capable display with Windows HDR (or OS HDR passthrough) enabled

---

## Installation / 安装步骤

1. Copy the files into your mpv config directory (on Windows, usually `%APPDATA%\mpv\` or `portable_config\` next to `mpv.exe`):
   将文件放入 mpv 配置目录（Windows 通常为 `%APPDATA%\mpv\` 或 `mpv.exe` 同级 `portable_config\`）：
   ```text
   mpv/
   ├── mpv.conf
   ├── input.conf
   ├── scripts/
   │   └── hdr-gain.lua
   └── shaders/
       └── hdr-boost.glsl
   ```
2. Merge the HDR/Dolby Vision sections from `mpv_example.conf` into your `mpv.conf`.  
   将 `mpv_example.conf` 中的配置合并到你的 `mpv.conf`。
3. Merge the keybindings from `input_example.conf` into your `input.conf`.  
   将 `input_example.conf` 中的快捷键合并到你的 `input.conf`。

---

## Keybindings / 快捷键

| Key / 按键 | Action / 功能 |
| :--- | :--- |
| `Alt + ]` / `Alt + [` | Highlight boost `+0.1` / `-0.1`（高光拉伸增益微调） |
| `Ctrl + Alt + ]` / `Ctrl + Alt + [` | Base/mid-tone gain `+0.05` / `-0.05`（基准/中暗部增益微调） |
| `Alt + 0` | Reset gains to default（重置增益） |
| `F7` | Toggle real-time HUD（开关实时 HUD） |
| `Alt + UP` / `Alt + DOWN` | Adjust `target-peak` `±50 nit`（实时调整目标峰值） |

---

## Display Tuning Notes / 不同显示器适配建议

* **Default Profile / 默认基准**：Tuned for ~1500–1600 nit OLED monitors (`target-peak=1600`, `base_gain=2.80`, `hi_boost=3.3`).
* **~1000 nit OLED**：Change `target-peak=1000` in `mpv.conf` (and matching peak ceiling in the shader/script if applicable).
* **High-Brightness Mini-LED (HDR1400 / 1600)**：Because Mini-LED sustains much higher full-screen brightness than OLED, consider lowering `base_gain` (e.g., `2.20–2.50`) if shadows look lifted or daytime skies feel overly bright, and adjust `target-peak` to your display's actual clipping point.

---

## Troubleshooting / 常见问题

* **Black screen, crash on startup, or HDR not triggering / 播放黑屏、闪退或无法触发 HDR**：  
  The default config uses `gpu-api=vulkan`, which may not work properly on older GPUs, integrated graphics, or certain drivers. Open `mpv.conf` (or `portable_config/mpv.conf` in the Windows portable bundle) and change `gpu-api=vulkan` to:  
  默认配置使用 `gpu-api=vulkan`，部分老显卡、核显或旧驱动可能不兼容。请打开 `mpv.conf`（整合包路径为 `portable_config/mpv.conf`），将 `gpu-api=vulkan` 改为：
  ```ini
  gpu-api=d3d11   # Windows recommended fallback / Windows 推荐备选
  # or / 或者
  gpu-api=auto    # Auto-detect / 自动选择
  ```

---

## License

MIT License
