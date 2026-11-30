set shell := ["bash", "-euo", "pipefail", "-c"]

app_name := "Prove It"
bundle_id := "com.davidpdrsn.prove-it"
app_dir := env("PROVE_IT_APP_DIR", home_directory() / "Applications")
bin_dir := env("PROVE_IT_BIN_DIR", home_directory() / ".local/bin")
# pi loads skills from here. See nix/home/pi-agent.nix in ~/config.
skill_dir := env("PROVE_IT_SKILL_DIR", home_directory() / "config/agents/skills/prove-it")
bundle := ".build/" + app_name + ".app"
lsregister := "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# Always use the system Swift toolchain, also inside `nix develop`.
swift := "env -u SDKROOT -u DEVELOPER_DIR /usr/bin/xcrun swift"
# SwiftPM links through swiftc, which passes the SDK to clang as --sysroot.
# Clang reads the SDK version only from -isysroot or SDKROOT, so without this
# the binary records the deployment target, macOS 14, as its SDK version.
# AppKit then draws the window in the macOS 14 style, with black lines under
# the toolbar and between the sidebar and the detail.
sdk_flags := "-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc " + `env -u SDKROOT -u DEVELOPER_DIR /usr/bin/xcrun --show-sdk-path`

default:
    @just --list

# Build the CLI and the app in release mode
build:
    {{ swift }} build -c release {{ sdk_flags }}

# Run the tests
test:
    #!/usr/bin/env bash
    set -euo pipefail
    flags=()
    # The Command Line Tools ship swift-testing outside the default search paths
    # and without the Foundation overlay module. Xcode doesn't need this.
    developer_dir="$(xcode-select -p)"
    if [[ "$developer_dir" == *CommandLineTools* ]]; then
      frameworks="$developer_dir/Library/Developer/Frameworks"
      flags=(
        -Xswiftc -F -Xswiftc "$frameworks"
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays
        -Xlinker -F -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$frameworks"
      )
    fi
    {{ swift }} test "${flags[@]}"

# Render Resources/AppIcon.png from Resources/AppIcon.svg with the flake's resvg
icon:
    resvg="$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#resvg)/bin/resvg"; \
      "$resvg" Resources/AppIcon.svg Resources/AppIcon.png

# Run the app without bundling it
run:
    {{ swift }} run {{ sdk_flags }} ProveIt

# Run the CLI, for example `just cli send shot.png`
cli *args:
    {{ swift }} run prove-it {{ args }}

# Build and assemble .build/Prove It.app
bundle: build
    #!/usr/bin/env bash
    set -euo pipefail
    bin="$({{ swift }} build -c release --show-bin-path)"
    rm -rf "{{ bundle }}"
    mkdir -p "{{ bundle }}/Contents/MacOS" "{{ bundle }}/Contents/Resources"
    cp "$bin/ProveIt" "{{ bundle }}/Contents/MacOS/ProveIt"
    cp Resources/Info.plist "{{ bundle }}/Contents/Info.plist"
    env -u SDKROOT -u DEVELOPER_DIR /usr/bin/xcrun swift scripts/make-icns.swift \
      Resources/AppIcon.png "{{ bundle }}/Contents/Resources/AppIcon.icns"
    codesign --force --sign - "{{ bundle }}"
    echo "Built {{ bundle }}"

# Install the app, the CLI and the agent skill. Restarts the app if it's running.
install: bundle
    #!/usr/bin/env bash
    set -euo pipefail
    bin="$({{ swift }} build -c release --show-bin-path)"
    app="{{ app_dir }}/{{ app_name }}.app"

    # Stop the running app before replacing its bundle. SIGTERM, then wait up
    # to 5 seconds for it to exit, then SIGKILL.
    was_running=false
    if pgrep -x ProveIt >/dev/null; then
      was_running=true
      pkill -x ProveIt || true
      for _ in $(seq 50); do
        pgrep -x ProveIt >/dev/null || break
        sleep 0.1
      done
      pkill -9 -x ProveIt || true
    fi

    mkdir -p "{{ app_dir }}" "{{ bin_dir }}"
    rm -rf "$app"
    cp -R "{{ bundle }}" "$app"
    # Register the installed copy, and forget the build copy so `prove-it send`
    # never launches .build/Prove It.app by bundle id.
    "{{ lsregister }}" -u "{{ bundle }}" 2>/dev/null || true
    "{{ lsregister }}" -f "$app"
    install -m 755 "$bin/prove-it" "{{ bin_dir }}/prove-it"
    # Write the skill with the installed CLI so it always matches that binary.
    mkdir -p "{{ skill_dir }}"
    "{{ bin_dir }}/prove-it" skill > "{{ skill_dir }}/SKILL.md"

    if $was_running; then
      open -g "$app"
      echo "Restarted {{ app_name }}"
    fi
    echo "Installed $app"
    echo "Installed {{ bin_dir }}/prove-it"
    echo "Installed {{ skill_dir }}/SKILL.md"
    case ":$PATH:" in
      *":{{ bin_dir }}:"*) ;;
      *) echo "note: {{ bin_dir }} isn't on your PATH" ;;
    esac

# Remove the installed app, CLI and skill. Keeps the inbox data.
uninstall:
    rm -rf "{{ app_dir }}/{{ app_name }}.app" "{{ bin_dir }}/prove-it" "{{ skill_dir }}"

# Send sample items to the inbox to try the app
demo:
    #!/usr/bin/env bash
    set -euo pipefail
    {{ swift }} build --product prove-it
    cli="$({{ swift }} build --show-bin-path)/prove-it"
    dir="$(mktemp -d)"
    cat > "$dir/logo.svg" <<'EOF'
    <svg xmlns="http://www.w3.org/2000/svg" width="240" height="160"><rect width="240" height="160" rx="24" fill="#4f46e5"/><text x="120" y="95" font-size="40" text-anchor="middle" fill="white" font-family="Helvetica">Prove It</text></svg>
    EOF
    screencapture -x "$dir/screen.png"
    "$cli" send "$dir/screen.png" "$dir/logo.svg" Sources/ProveItCore/Inbox.swift \
      --title "Demo review" --message "Try the viewers, then approve or request changes." --agent demo
    if command -v ffmpeg >/dev/null; then
      ffmpeg -loglevel error -f lavfi -i testsrc=duration=3:size=640x360:rate=30 -pix_fmt yuv420p "$dir/test.mp4"
      "$cli" send "$dir/test.mp4" --title "Demo video" --message "Step through it frame by frame." --agent demo
    fi
    for color in 4f46e5 059669 e11d48; do
      sed "s/4f46e5/$color/" "$dir/logo.svg" > "$dir/logo-$color.svg"
    done
    "$cli" suggest "$dir"/logo-4f46e5.svg "$dir"/logo-059669.svg "$dir"/logo-e11d48.svg \
      --title "Demo suggestions: logo color" --message "Pick one with ⌘↩, or reject them all." --agent demo

# Drive the app with the keyboard from Tests/UI/keyboard.script. Runs off screen and never takes focus.
ui-test: bundle
    #!/usr/bin/env bash
    set -euo pipefail
    bin="$({{ swift }} build -c release --show-bin-path)"
    out=".build/ui-test"
    rm -rf "$out" && mkdir -p "$out"
    export PROVE_IT_HOME="$(mktemp -d)"
    trap 'rm -rf "$PROVE_IT_HOME"' EXIT
    send() { "$bin/prove-it" "$@" --agent ui-test --no-open >/dev/null; sleep 1.1; }
    send send Tests/UI/fixtures/screen.png Tests/UI/fixtures/icon.svg Sources/ProveItCore/Inbox.swift --title proof \
      --message "Check the colors."
    send send Tests/UI/fixtures/clip.mp4 --title video --message "$(cat Tests/UI/fixtures/long-message.txt)"
    for color in 4f46e5 059669 e11d48; do
      sed "s/F472B6/$color/" Tests/UI/fixtures/icon.svg > "$PROVE_IT_HOME/icon-$color.svg"
    done
    send suggest "$PROVE_IT_HOME"/icon-4f46e5.svg "$PROVE_IT_HOME"/icon-059669.svg "$PROVE_IT_HOME"/icon-e11d48.svg --title suggestions
    send send --text "Something to reject" --title reject
    "{{ bundle }}/Contents/MacOS/ProveIt" --harness Tests/UI/keyboard.script --out "$out"
    echo "Snapshots in $out"

# Format Swift sources
fmt:
    swiftformat Sources Tests Package.swift
