# KSSpoof standalone Theos module

This directory preserves the supplied Tweak.xm as a separate rootless Theos module. The Substrate filter is installed as `KSSpoof.plist`, and the supplied fingerprint JSON is placed at the path expected by the tweak (`/var/jb/Library/KSSnapshot/fp.json`).

Build on a machine with Theos and an iOS SDK installed:

```sh
make package
```

The module is scoped by its filter to `com.kuaishou.nebula`. The build has not been run in this workspace because clang, xcrun, and Theos are unavailable here.
