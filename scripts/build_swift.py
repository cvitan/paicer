#!/usr/bin/env python3
"""Build the Swift package in bindings/swift, and test the iPhone app in ios.
Needs a Mac with Xcode and Rust.

    python3 scripts/build_swift.py          # build the core and its Swift code
    python3 scripts/build_swift.py --test   # then run the package's tests in a simulator
    python3 scripts/build_swift.py --app    # then run the app's quick tests in a simulator
    python3 scripts/build_swift.py --taps   # then tap through the app in a simulator

Builds for iPhone and for the simulator of the Mac it runs on.
"""

import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "bindings/swift"
BUILD, SOURCES = PACKAGE / "build", PACKAGE / "Sources/PaicerCore"
PHONE = "aarch64-apple-ios"
SIMULATOR = "aarch64-apple-ios-sim" if platform.machine() == "arm64" else "x86_64-apple-ios"
# The oldest iOS the package supports. Package.swift names it too.
ENV = dict(os.environ, IPHONEOS_DEPLOYMENT_TARGET="17.0")


def run(*command, cwd=PACKAGE):
    print("+", *command, flush=True)
    subprocess.run(command, cwd=cwd, env=ENV, check=True)


def build():
    if shutil.which("rustup"):
        run("rustup", "target", "add", PHONE, SIMULATOR)
    for target in (PHONE, SIMULATOR):
        run("cargo", "build", "--locked", "--release", "--lib", "--target", target)

    # UniFFI reads what to generate from a library built for this Mac.
    run("cargo", "build", "--locked", "--features", "generate")
    generated = BUILD / "generated"
    shutil.rmtree(BUILD, ignore_errors=True)
    library = "target/debug/libpaicer_swift.dylib"
    run(
        *("cargo", "run", "--locked", "--features", "generate", "--bin", "generate", "--"),
        *("generate", "--library", library, "--language", "swift", "--no-format"),
        *("--out-dir", str(generated)),
    )
    SOURCES.mkdir(parents=True, exist_ok=True)
    shutil.move(generated / "PaicerCore.swift", SOURCES / "PaicerCore.swift")
    (generated / "PaicerCoreFFI.modulemap").rename(generated / "module.modulemap")

    libraries = []
    for target in (PHONE, SIMULATOR):
        archive = f"target/{target}/release/libpaicer_swift.a"
        libraries += ["-library", archive, "-headers", str(generated)]
    output = str(BUILD / "PaicerCoreFFI.xcframework")
    run("xcodebuild", "-create-xcframework", *libraries, "-output", output)


def simulator():
    """Return the id of an iPhone simulator with the newest iOS."""
    listing = subprocess.check_output(
        ["xcrun", "simctl", "list", "devices", "available", "--json"], text=True, encoding="utf-8"
    )
    phones = [
        ([int(part) for part in version[1].split("-")], device["udid"])
        for runtime, devices in json.loads(listing)["devices"].items()
        # Some runtimes are for a single phone, such as iOS-27-2-iPhone19-4.
        if (version := re.search(r"\.iOS-(\d+(?:-\d+)*)$", runtime))
        for device in devices
        if device["name"].startswith("iPhone")
    ]
    if not phones or max(phones)[0] < [17]:
        raise SystemExit("No simulator with iOS 17 or later. Add one in Xcode's settings.")
    phone = max(phones)[1]
    # Tests that start while it is still booting can fail on a slow Mac.
    run("xcrun", "simctl", "bootstatus", phone, "-b")
    return phone


def test(*options, cwd=PACKAGE, results):
    """Run tests in a simulator, and say why they failed: xcodebuild may only name them."""
    phone, results = f"id={simulator()}", ROOT / results
    shutil.rmtree(results, ignore_errors=True)
    try:
        run(
            *("xcodebuild", "test", "-quiet", *options, "-destination", phone),
            *("-resultBundlePath", str(results)),
            cwd=cwd,
        )
    except subprocess.CalledProcessError:
        if results.exists():
            summary = ("get", "test-results", "summary", "--path", str(results))
            subprocess.run(["xcrun", "xcresulttool", *summary])
        raise SystemExit("The tests failed.") from None


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--test", action="store_true", help="also test the package in a simulator")
    parser.add_argument("--app", action="store_true", help="also run the app's quick tests")
    parser.add_argument("--taps", action="store_true", help="also tap through the app")
    args = parser.parse_args()
    build()
    if args.test:
        test(
            *("-scheme", "PaicerCore", "-derivedDataPath", "build/derived"),
            results="bindings/swift/build/tests.xcresult",
        )
    targets = ["PaicerTests"] * args.app + ["PaicerUITests"] * args.taps
    if targets:
        test(
            *("-project", "ios/Paicer.xcodeproj", "-scheme", "Paicer"),
            *("-derivedDataPath", "ios/build", "CODE_SIGNING_ALLOWED=NO"),
            *(f"-only-testing:{target}" for target in targets),
            cwd=ROOT,
            results="ios/build/tests.xcresult",
        )
