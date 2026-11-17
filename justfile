set shell := ["bash", "-euo", "pipefail", "-c"]

app_name := "Prove It"
bundle_id := "com.davidpdrsn.prove-it"
app_dir := env("PROVE_IT_APP_DIR", home_directory() / "Applications")
bin_dir := env("PROVE_IT_BIN_DIR", home_directory() / ".local/bin")
bundle := ".build/" + app_name + ".app"
lsregister := "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# Always use the system Swift toolchain, also inside `nix develop`.
swift := "env -u SDKROOT -u DEVELOPER_DIR /usr/bin/xcrun swift"

default:
    @just --list

# Build the CLI and the app in release mode
build:
    {{ swift }} build -c release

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

# Run the app without bundling it
run:
    {{ swift }} run ProveIt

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
    codesign --force --sign - "{{ bundle }}"
    echo "Built {{ bundle }}"

# Install the app to ~/Applications and the CLI to ~/.local/bin
install: bundle
    #!/usr/bin/env bash
    set -euo pipefail
    bin="$({{ swift }} build -c release --show-bin-path)"
    was_running=false
    if pgrep -xq ProveIt; then
      was_running=true
      osascript -e 'quit app id "{{ bundle_id }}"' || pkill -x ProveIt || true
      sleep 1
    fi
    mkdir -p "{{ app_dir }}" "{{ bin_dir }}"
    rm -rf "{{ app_dir }}/{{ app_name }}.app"
    cp -R "{{ bundle }}" "{{ app_dir }}/"
    "{{ lsregister }}" -f "{{ app_dir }}/{{ app_name }}.app"
    install -m 755 "$bin/prove-it" "{{ bin_dir }}/prove-it"
    if $was_running; then open -g -b "{{ bundle_id }}"; fi
    echo "Installed {{ app_dir }}/{{ app_name }}.app"
    echo "Installed {{ bin_dir }}/prove-it"
    case ":$PATH:" in
      *":{{ bin_dir }}:"*) ;;
      *) echo "note: {{ bin_dir }} isn't on your PATH" ;;
    esac
    echo "Install the agent skill with: prove-it skill > ~/.claude/skills/prove-it/SKILL.md"

# Remove the installed app and CLI. Keeps the inbox data.
uninstall:
    rm -rf "{{ app_dir }}/{{ app_name }}.app" "{{ bin_dir }}/prove-it"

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

# Format Swift sources
fmt:
    swiftformat Sources Tests Package.swift
