# QuickShot for Linux

The Linux version uses GTK 4 and was built and tested on Ubuntu 24.04 x64. The desktop screenshot picker controls which capture modes are available.

## Build and run

From the repository root on Ubuntu 24.04, install the system libraries and launch QuickShot:

```sh
sudo apt install python3-gi python3-gi-cairo gir1.2-gtk-4.0 xdg-desktop-portal
./platforms/linux/quickshot-linux
```

To build a local Debian package and install its desktop launcher:

```sh
./platforms/linux/package.sh
sudo apt install ./dist/linux/quickshot-linux_0.1.0_all.deb
```

Use **Capture** to open your desktop’s screenshot picker, or **Open image** to annotate a PNG, JPEG or TIFF. **History** retains editable screenshots on your device. Use **Copy image**, **Save PNG**, or **Export PDF** to share a finished version.

## Tests

Install `dbus-x11`, `xvfb`, `xauth` and `poppler-utils`, then run:

```sh
GTK_A11Y=none GSK_RENDERER=cairo PYTHONPATH=platforms/linux \
  dbus-run-session -- xvfb-run -a /usr/bin/python3 -m unittest discover -s platforms/linux/tests -v
```

Automated capture tests use synthetic images and a test portal. Picker options and permission prompts depend on your Linux desktop.
