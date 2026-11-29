# JailbreakTestTweak 0.4.1

This build is a coexistence diagnostic for the `mod_hw_for_ios` profile tweak.
It is loaded only in `com.kuaishou.nebula`, checks whether a `mod_hw` image is
present, and writes one diagnostic message to the system log.

It installs no Objective-C or C hooks and does not change the target process's
file checks, URL handling, device values, or profile data. The package version
is bumped so the test build can be distinguished from the previous 0.4.0
artifact.

The `mod_hw_for_ios` filter includes this test bundle in its own list. That
allows both dylibs to load in the same process while keeping the diagnostic
tweak passive.

Build with `./build-deb.sh`, install the resulting package, then inspect the
device log for the `[JBT-DIAG]` line. It reports whether a `mod_hw` image was
loaded in the test process.
