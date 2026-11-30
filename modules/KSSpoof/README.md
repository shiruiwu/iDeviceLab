# KSSpoof standalone Theos module

This directory contains the supplied pure fingerprint Tweak.xm as a standalone rootless Theos module. `filter.plist` is the requested filter source; Theos requires the build-time filename `KSSpoof.plist`, which contains the same bundle filter and is installed with the dylib. Both target only `com.kuaishou.nebula`. The supplied fingerprint JSON is placed at the path expected by the tweak (`/var/jb/Library/KSSnapshot/fp.json`).

At each process start, `%ctor` loads `fp.json`; if it cannot be read or parsed, the built-in iPhone 12 profile is used. A new IDFV is generated for each process start. Other configured fingerprint values are loaded from the same profile.

Build on a machine with Theos and an iOS SDK installed:

```sh
make package
```

The module is scoped by its filter to `com.kuaishou.nebula`. GitHub Actions builds and verifies the rootless DEB on pushes to the module branch.
