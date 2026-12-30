# NVControl

Native macOS GPU settings and monitoring for [NVDriver](https://github.com/lzhoang2801/NVDriver). The app uses Swift 6, SwiftUI, AppKit, IOKit and VideoToolbox. The interface supports Vietnamese and English.

## How NVControl reads this Mac

Opening NVControl reads the selected NVAccelerator and its PCI parent. The menu agent samples live counters without creating a Metal rendering context. The main window reads the local session, startup arguments, and installed driver components asynchronously. It does not install a profile on first launch.

- **Driver detection** matches the selected accelerator to its Metal device and checks the UUID of the loaded NVMTLDriver and shader compiler against the files on disk before scanning known keys. Kernel options require the UUID of an installed NVRMOpen or NVGeForce binary to match the corresponding loaded extension. NVControl also checks device capabilities such as Tensor Core, ZCULL and compression support. A build without a readable matching binary can still show telemetry. Its unverified settings stay hidden.
- **Metal settings** show the per-user launchd override for newly launched apps. **Unset** means no session override was found. Unknown values are distinct from explicit on and off settings. NVControl cannot inspect private decisions inside an already running renderer. On drivers that use the old TF32 variable as a fallback for the FP16 tolerance level, only one editor appears.
- **Boot** separates arguments in use from those saved in NVRAM. The controls edit the next startup. A bootloader can supply its own values during startup. Compare them again after reboot. TGP and BAR1 readings come from the registry when available.
- **Apply** previews changed keys, checks for external edits, and requires a successful backup before writing. NVControl uses an administrator prompt for NVRAM changes and reads back writes. An error can leave a partial change, so the app reads the machine again and shows any remaining edits. Optional persistence uses the app's own login agent. Recognized assignments from other login agents remain under their original owner.
- **Presets, imports and backups** are reviewed before saving. Only supported driver options can be written. Importing a JSON profile merges compatible values. It leaves unrelated settings and the current display untouched. Backup restore edits the supported driver parameters and leaves unrelated boot arguments alone.
- **App Profiles** starts a new `.app` instance with `NSWorkspace` or runs a `.jar` with Java. The Terminal preview uses the same launch plan, including `open -n --env` for app bundles. A target may restrict multiple instances or ignore overrides.

The GPU name is a display label. Architecture comes from NVArch, NVSMVersion and NVChipset. If those fields are absent or disagree, the family remains unknown. Explicit VRAM capacity takes priority over a sum of used and free bytes from one sample. A missing counter leaves the total unavailable. The Metal working-set recommendation is a separate metric.

## Java, Minecraft and launchers

1. In **App Profiles**, select the `.jar` or launcher `.app`. Choose the JDK required by the game or modpack. **Select Java** lists detected runtimes with versions from their local metadata. You can also browse to an executable, a Java home or a JDK bundle, including a runtime managed by Prism, Adoptium or Azul.
2. Enter additional JVM flags in the profile, for example `-XX:+UseG1GC -Dname="My Game"`. Set `-Xmx` only if needed. Use one token per option, with quotes around spaces and `--key=value` for long options. Omit the target and `-jar`. The app does not evaluate shell expressions.
3. Leave the default backend for normal Java. Choose **Java / LWJGL Vulkan** for a Vulkan game or compatible mod. The profile supplies `-Dorg.lwjgl.vulkan.libname` from the detected WSI unless you supply your own value. Choose **OpenGL Zink** for an OpenGL game. Selecting a JAR alone never changes the graphics backend.
4. Save and launch. **Copy JVM flags** produces one line for a launcher’s Java arguments field. **Copy Env** supplies separate `KEY=value` rows. In Prism, MultiMC or Modrinth, use the instance settings that the launcher supports. Copy the flags only once and avoid setting the same heap option in two places. **For Launchers** also offers wrapper commands if installed.

Direct JAR launches use an explicit selection first, followed in automatic mode by `JAVA_HOME`, `/usr/libexec/java_home`, user and system JDK bundles, and Homebrew installations. An unavailable explicit selection fails visibly. The system Java stub is a last resort for launches without dynamic linker overrides. Zink requires a real Java executable. NVControl launches it directly in the JAR’s directory.

Profile flags normally precede `-jar`. For a launcher JAR that starts another JVM, enable **Pass flags through the environment for child JVMs**. An `.app` automatically uses the environment. Select `_JAVA_OPTIONS` or, if the launcher clears that variable, `JAVA_TOOL_OPTIONS`. Direct JAR launches with profile flags clear inherited `_JAVA_OPTIONS`, `JAVA_TOOL_OPTIONS` and `JDK_JAVA_OPTIONS` before applying the profile. An explicit JDK sets `JAVA_HOME`. Launchers may choose their own Java, and protected processes can drop `DYLD_*`. In those cases configure the game instance directly. No global launchd changes are made by these profiles.

For a JavaFX launcher such as TLauncher, try `-Dprism.order=sw` via `JAVA_TOOL_OPTIONS` if its interface crashes during graphics initialization. This selects software rendering for JavaFX. Check the game's own OpenGL renderer line for `zink` and `MESA_NVK`. If the runtime supports `NVKZINK_ASYNC_SWAP`, NVControl keeps swaps off GLThread by default. Leave **Zink async swap** off and try disabling **Zink GLThread** and **Zink No-Error**. The controls depend on support in the installed runtime.

## NVK and Zink availability

The optional Vulkan and OpenGL backends use the [NVK runtime from the xnpty/NVDriver fork](https://github.com/xnpty/NVDriver/tree/master/src/userspace/nvk). They require NVSharedUserClient ABI v2 or newer on an accelerator. NVControl checks the Vulkan ICD against the WSI and the native renderer in the same installation. Zink also requires its native library, CGL, interposer and the `libvulkan.1.dylib` link to that WSI. See the fork’s [build script](https://github.com/xnpty/NVDriver/blob/master/tools/build_nvk_stack.sh). Use **Select NVK folder** to keep a separate installation for a profile. NVControl rechecks it before launching. A missing or incomplete selection will never silently switch to another installation. Without a profile override, an explicit `NVK_RUNTIME_DIR` in NVControl’s environment selects one installation. The default location is `/Library/NVDriver/nvk`.

Both Vulkan loader variables name the verified ICD. Only Zink adds the library path and interposer. The driver manages memory budgets and BAR apertures. The optional descriptor buffer setting requires matching runtime symbols and a full BAR aperture on all detected NVK accelerators. A missing component disables only the affected backend. If a saved backend becomes unavailable, edit the profile and select the system default or restore the runtime.

## Launch an app with a Metal GPU

In **App Profiles**, add a macOS application and choose **Pin Exact GPU**. Save the profile, quit the target app, then click **Launch**. You can change the GPU on the saved card. Existing profiles keep **macOS default**, which passes no GPU filter. GPU-only profiles work without any NVMTL settings. WindowServer settings belong in Performance.

NVControl lists Metal devices independently of the NVIDIA monitoring selector. It saves a model and service location, then resolves the current registry ID on each launch. It tests the undocumented process-local `ALLOWED_GPU_IDS` filter in fresh processes with both a negative control and the selected GPU. Each pinned device must pass its own filter test. A Metal override must be supported by every selected device. Missing, ambiguous and unverified selections block launch until you choose again. Refresh with ⌘R after connecting or removing a GPU.

The filter affects Metal in the new process. Apps using separate helpers or other graphics APIs can ignore it. A successful launch is not proof of which GPU rendered a frame. This does not switch the display path, enable a disabled GPU, or change global settings. A muxless laptop needs working Metal drivers for both GPUs and compatible display sharing. Copy the Terminal command again after a reboot or a GPU change because registry IDs can change. Metal filters do not guarantee Vulkan device selection.

Run `dist/NVControl.app/Contents/MacOS/NVControl --probe-launch-gpus` to check each visible device on a given macOS build. VideoToolbox support is reported separately from active sessions and from GPU-specific capabilities.

## Interface

The sidebar and settings use Liquid Glass where available and a material fallback on earlier systems. Click or drag a switch or segmented control. On the Performance page you can also swipe horizontally to move one section at a time. Reduce Motion and Reduce Transparency are respected.

Only the incoming page slides into place. The window keeps recently visited pages available during rapid navigation and releases inactive views after about 18 seconds without switching tabs or when the window is hidden. The selected section and pending settings live in the window model so they survive view eviction. Closing the main window ends its process and drops uncommitted edits.

Telemetry charts retain at most 60 samples. The chip responds to pointer movement and uses no animation loop at rest.

The menu panel shows current temperature, GPU load, power and VRAM. **GPU Details** expands in place. **NVDriver Settings** opens Performance. Icon Only pauses menu polling while the panel is closed. On Demand pauses window sampling when hidden. Use **⌘R** to refresh the main window.

Display adjustments use the selected display’s initial color table as a reference. Each change is read back. **Restore colors** restores that reference. The separate **macOS Smoothness** preference in System checks all five animation preferences, saves the existing values before enabling the preset and restores them when turned off. Changes may require signing in again.

## Build and verify

Build with a Swift 6 toolchain and a macOS SDK that provides the UI APIs. The minimum deployment target is macOS 13. Newer visual effects use availability checks.

```bash
swift test
swift test -c release
bash scripts/build_app.sh
open dist/NVControl.app
```

The build script creates an ad hoc signed app for the build architecture. GPU acceleration requires matching driver and runtime binaries. Run `dist/NVControl.app/Contents/MacOS/NVControl --probe` to check local hardware, telemetry and video decoding. The tests simulate configuration writes in memory and never edit the host's driver, display or login preferences.
