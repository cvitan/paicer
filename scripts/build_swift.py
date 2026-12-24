#!/usr/bin/env python3
"""Build the Swift package in bindings/swift, and test the iPhone app in ios.
Needs a Mac with Xcode and Rust.

    python3 scripts/build_swift.py          # build the core and its Swift code
    python3 scripts/build_swift.py --test   # then run the package's tests in a simulator
    python3 scripts/build_swift.py --app    # then run the app's tests in a simulator

Builds for iPhone and for the simulator of the Mac it runs on.
"""

import argparse
import json
import os
from pathlib import Path
import platform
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
        ([int(part) for part in runtime.split(".iOS-")[1].split("-")], device["udid"])
        for runtime, devices in json.loads(listing)["devices"].items()
        if ".iOS-" in runtime
        for device in devices
        if device["name"].startswith("iPhone")
    ]
    if not phones or max(phones)[0] < [17]:
        raise SystemExit("No simulator with iOS 17 or later. Add one in Xcode's settings.")
    return max(phones)[1]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--test", action="store_true", help="also test the package in a simulator")
    parser.add_argument("--app", action="store_true", help="also test the app in a simulator")
    args = parser.parse_args()
    build()
    if args.test:
        run(
            *("xcodebuild", "test", "-quiet", "-scheme", "PaicerCore"),
            *("-destination", f"id={simulator()}", "-derivedDataPath", "build/derived"),
        )
    if args.app:
        run(
            *("xcodebuild", "test", "-quiet", "-project", "ios/Paicer.xcodeproj"),
            *("-scheme", "Paicer", "-destination", f"id={simulator()}"),
            *("-derivedDataPath", "ios/build", "CODE_SIGNING_ALLOWED=NO"),
            cwd=ROOT,
        )
