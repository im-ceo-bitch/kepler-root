// Qt 6.10.2's static iOS QPA references Mach-O _main from its standalone
// application trampoline even when embedded in a dynamic framework.
// Root's SwiftUI executable owns UIApplicationMain. Qt's isQtApplication()
// stays false (we never call qt_main_wrapper), so that trampoline is not used.
// Resolve the reference privately, without exporting a second application
// entry point or allowing undefined symbols/dynamic lookup. Trap if this
// invariant is violated rather than recursively starting UIKit.
#if !defined(__APPLE__)
#error This translation unit is only for the Apple iOS Lab framework.
#endif
extern "C" __attribute__((visibility("hidden"))) int
spyderLabUnexpectedQtMain(int, char **) asm("_main");
extern "C" int spyderLabUnexpectedQtMain(int, char **) { __builtin_trap(); }
