# VOCR

VOCR is an OCR and AI-powered screen recognition tool for macOS, designed to help VoiceOver users navigate inaccessible interfaces and understand visual content. It integrates directly with VoiceOver, allowing for seamless navigation of recognized text and AI-driven image analysis.

## Demo

### OCR

[![Youtube Demo: VOCR 2.0 for Mac w/Chi Kim](https://img.youtube.com/vi/_9EIYUPyXao/maxresdefault.jpg)](https://www.youtube.com/watch?v=_9EIYUPyXao)
{% include youtube.html id="_9EIYUPyXao" %}    

### Computer Use

Check out the [demo for Computer Use](https://github.com/user-attachments/assets/c465d6e8-236c-4a93-980b-ef237f5c87ef) where I put VOCR through a series of different UI tasks.

---

## **WARNING**: USE AT YOUR OWN RISK!

VOCR is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY, expressed or implied, of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. Please see the [GNU General Public License](http://www.gnu.org/licenses/) for more details.

---

## Download

Get the latest version here: [VOCR v3.1.1-beta.3](https://github.com/chigkim/VOCR/releases/download/v3.1.1-beta.3/VOCR_v3.1.1-beta.3.zip).

---

## Setup

To ensure VOCR works properly, follow these steps in order:

1. **Install:** Unzip the downloaded file and move the VOCR application to your **Applications** folder.
2. Open VoiceOver Utility and check allow VoiceOver to be controlled with AppleScript in the general category.
3. **Launch & Grant Permissions:** Launch VOCR. A permissions window will appear. Click the action buttons for each row to grant the following:
   - **Accessibility:** Required for OCR and window interaction.
   - **Screen Recording:** Required to capture screen content.
   - **VoiceOver (Automation):** Required for cursor control and speaking results.
   - **Camera:** Optional for capturing images with camera.
   - **Notifications:** Optional for update alerts.
   - Note that for each permission, you will be directed to the System Settings window, as required by macOS.
4. **Screen Configuration:** 
   - Ensure the **Screen Curtain** is OFF (`VO + Shift + F11`).
   - Hide **VoiceOver Visuals** (`VO + Command + F11`) to prevent them from interfering with scans.
5. **Restart & Verify:** Once Accessibility and Screen Recording permissions are granted, restart VOCR. Press `Command + Shift + Control + W` to perform your first scan. You should hear a beep followed by "finished."

---

## Features

### OCR Modes
- **Scan Window (`Cmd + Shift + Control + W`):** Recognizes text in the currently focused window.
- **Scan VO Cursor (`Cmd + Shift + Control + V`):** Recognizes the specific element under the VoiceOver cursor (useful for video players or social media images).
- **Real-Time OCR (`Cmd + Shift + Control + R`):** Continuously monitors the screen and reports new content, such as live subtitles.

### AI Integration

VOCR can communicate with any platform compatible with the OpenAI Chat Completion API. Examples include Claude, Gemini, OpenAI, OpenRouter, and local engines such as Ollama and Llama.cpp.

- **Ask AI (`Cmd + Shift + Control + A`):** Ask a question about the last scan or an image file in Finder.
- **Explore with AI (`Cmd + Shift + Control + E`):** Analyzes the image to identify and describe different layout areas.
- **Camera Capture (`Cmd + Shift + Control + C`):** Take a photo with your webcam and analyze it with AI.
- **Computer Use (`Cmd + Shift + Control + U`):** Let AI control apps using mouse and keyboard commands to perform a task. During a task, the same shortcut pauses it and offers Pause (Return), Stop Task, or Cancel (Escape), which continues the task. While paused, it offers Resume (Return) with an optional new instruction, Stop Task, or Cancel (Escape), which stays paused.
- **Toggle Speak Assistant Message:** Command+Control+S (Only Available during Computer Use)

To manage models and API keys, go to the **VOCR Menu > Presets > Preset Manager**.

When the task is completed, the token usage and trace log will be copied to the clipboard.

If you notice Computer Use enters a loop while attempting the same task, either stop the task or pause and resume it with a different instruction.

---

## Keyboard Shortcuts

### Global Shortcuts
| Shortcut | Action |
| :--- | :--- |
| `Cmd + Shift + Control + S` | Open VOCR Menu / Settings |
| `Cmd + Shift + Control + W` | Scan Window |
| `Cmd + Shift + Control + V` | Scan VoiceOver Cursor |
| `Cmd + Shift + Control + A` | Ask AI a Question |
| `Cmd + Shift + Control + R` | Toggle Real-Time OCR |
| `Cmd + Shift + Control + E` | Explore with AI |
| `Cmd + Shift + Control + U` | Computer Use |
| `Cmd + Shift + Control + C` | Camera Capture |

### Navigation Shortcuts (Active after a scan)
| Shortcut | Action |
| :--- | :--- |
| `Cmd + Control + Arrows` | Move through elements |
| `Cmd + Shift + Control + Arrows` | Move by character |
| `Cmd + Control + L` | Report current coordinates |
| `Cmd + Control + I` | Identify current object with AI |
| `Cmd + Control + Shift + Q` | View recognized QR codes and barcodes |
| `Escape` | Exit navigation |

---

## Settings

Access the VOCR Menu with `Cmd + Control + Shift + S` to customize:
- **OCR > Autoscan:** Automatically scan after clicking an item.
- **OCR > Detect Object:** Locate icons and objects without text.
- **OCR > Positional Audio:** Audio feedback that maps mouse location to sound frequency and panning.
- **AI > Use Preset Prompt:** Use the prompt from the selected preset without opening the Ask AI dialog.
- **AI > Speak Assistant Message:** To hear more detail from the assistant during Computer Use.
- **Launch on Login:** Automatically start VOCR when you log in.

---

## Troubleshooting

- **"Nothing Found":** Ensure the **Screen Curtain** is turned OFF.
- **No Speech during Navigation:** Ensure the **VoiceOver (Automation)** permission is granted in the Permissions window.
- **Permission Issues:** If permissions are not being recognized after a macOS update, choose **Reset All Permissions…** in the Permissions window (**Settings > Permissions…** in the VOCR menu). VOCR relaunches and asks for the permissions again. You can also run the reset script from the terminal:
  ```bash
  cd /path/to/vocr/folder
  ./reset_permissions.sh
  ```
  Alternatively, you can manually reset via terminal:
  ```bash
  tccutil reset All com.chikim.VOCR
  sudo tccutil reset All com.chikim.VOCR
  ```
- **Local AI:** If using Ollama, ensure you have pulled a vision model: `ollama pull qwen3.5`.

---
Enjoy using VOCR!
