# QuickShot

QuickShot is an open-source screenshot and annotation app for macOS and Linux. Capture a screenshot, add editable arrows, boxes and text, and export a PNG or printable PDF. Images and annotations stay on your device.

## Build from source

- [macOS build guide](#macos)
- [Linux build guide](platforms/linux/README.md)

## macOS

Install Apple's Command Line Tools on macOS. The build targets macOS 13 or later and was verified on Apple silicon running macOS 27.0.1. The build uses the Swift compiler and macOS tools, with no third-party packages.

```sh
./scripts/build-app.sh
open dist/Quickshot.app
```

The script builds for the Mac running it and ad-hoc signs the local app.

## Use

- Choose **Capture region**, **Capture window** or **Capture main display** from the app. macOS asks for Screen Recording permission the first time you capture. Follow the system prompt and relaunch the app if requested.
- Choose **Open image** to annotate an existing PNG, JPEG or TIFF without Screen Recording access.
- Use **Arrow**, **Box** and **Text** to mark up an image. Use **Select** to adjust your annotations.
- Copy or save a flattened PNG, or choose **Export PDF** to preview a printable copy. Select multiple entries in History to export one screenshot per page.

Everything stays on your Mac. QuickShot has no accounts, cloud storage or remote telemetry. It stores original images and editable annotations in its local History. Use History to reopen them or delete entries. Copies you exported to other locations remain there.

## Tests

```sh
./scripts/test-native.sh
```

The checks use synthetic images and exercise the app's capture adapter, editor, local history and export paths. They do not grant Screen Recording permission or exercise the macOS screen picker.

## License

The source is available under the [MIT License](LICENSE).
