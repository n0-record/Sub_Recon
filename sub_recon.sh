#!/bin/bash

SETUP_FLAG="./.sub-recon_ran_already"

# ── Loading Bar ───────────────────────────────────────────────────────────────
loading_bar() {
    local label="$1"
    local pid="$2"
    local width=40
    local i=0

    printf "  %-20s\n  [" "$label"
    while kill -0 "$pid" 2>/dev/null; do
        if [ $i -lt $width ]; then
            printf "#"
            i=$((i + 1))
        fi
        sleep 0.3
    done
    # Fill remaining if process finished before bar filled
    while [ $i -lt $width ]; do
        printf "#"
        i=$((i + 1))
    done
    printf "] done\n"
}

# ── Run only on first execution ───────────────────────────────────────────────
if [ ! -f "$SETUP_FLAG" ]; then
    echo "First run detected. Running initial setup..."
    echo ""

    install_go() {
        if command -v go >/dev/null 2>&1; then
            echo "  Go-Lib              Already present. Skipping..."
        else
            if command -v apt >/dev/null 2>&1; then
                (sudo apt update -qq && sudo apt install -y golang-go -qq) > /dev/null 2>&1 &
            elif command -v dnf >/dev/null 2>&1; then
                (sudo dnf install -y golang -q) > /dev/null 2>&1 &
            elif command -v pacman >/dev/null 2>&1; then
                (sudo pacman -Sy --noconfirm go) > /dev/null 2>&1 &
            elif command -v brew >/dev/null 2>&1; then
                (brew install go) > /dev/null 2>&1 &
            else
                echo "Unsupported package manager. Install Go manually."
                exit 1
            fi

            loading_bar "installing go" $!
            wait

            if command -v go >/dev/null 2>&1; then
                echo "  go                   Installed successfully."
            else
                echo "  go                   Installation failed. Aborting."
                exit 1
            fi
        fi

        export PATH="$PATH:$HOME/go/bin"
    }

    install_tool() {
        local tool="$1"

        if command -v "$tool" >/dev/null 2>&1; then
            echo "  $tool$(printf '%*s' $((20 - ${#tool})) '')Already present. Skipping..."
            return 0
        fi

        case "$tool" in
            subfinder)
                go install github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest > /dev/null 2>&1 &
                ;;
            assetfinder)
                go install github.com/tomnomnom/assetfinder@latest > /dev/null 2>&1 &
                ;;
            sublist3r)
                sudo apt install -y sublist3r -qq > /dev/null 2>&1 &
                ;;
            *)
                echo "Unknown tool: $tool"
                return 1
                ;;
        esac

        loading_bar "Installing $tool" $!
        wait
        hash -r

        if command -v "$tool" >/dev/null 2>&1; then
            echo "  $tool$(printf '%*s' $((20 - ${#tool})) '')installed successfully."
        else
            echo "  $tool$(printf '%*s' $((20 - ${#tool})) '')installation failed."
        fi
    }

    # Install Go first
    install_go

    echo ""

    # Install required tools
    for tool in subfinder assetfinder sublist3r; do
        install_tool "$tool"
    done

    touch "$SETUP_FLAG"
    echo ""
    echo "Initial setup complete."
    echo ""

else
    echo "Setup already completed. Skipping installation checks."
fi

# `go install` puts subfinder/assetfinder in ~/go/bin, which is often not on PATH.
# Add it on every run, not only during first-run setup.
export PATH="$PATH:$HOME/go/bin"

# =============================================================================
# sub_recon.sh - Automated Subdomain Reconnaissance Script
# Usage: ./sub_recon.sh -u "example.com"
# Tools required: subfinder, assetfinder, sublist3r
# =============================================================================

print_banner() {
    echo -e "\033[1;36m"
    echo '+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++'
    echo '  _________    ___.            __________                             '
    echo '  /   _____/__ _\_ |__          \______   \ ____   ____  ____   ____  '
    echo '  \_____  \|  |  \ __ \   ______ |       _// __ \_/ ___\/  _ \ /    \ '
    echo '  /        \  |  / \_\ \ /_____/ |    |   \  ___/\  \__(  <_> )   |  \'
    echo ' /_______  /____/|___  /         |____|_  /\___  >\___  >____/|___|  /'
    echo '         \/          \/                  \/     \/     \/           \/ '
    echo '++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++'
    echo -e "\033[0m"
}

print_banner

# ── Argument Parsing ──────────────────────────────────────────────────────────

# Show usage if no arguments provided
if [ $# -eq 0 ]; then
    echo "Usage: $0 -u <domain> | -L <domains_file>"
    echo "Examples:"
    echo "  $0 -u tesla.com"
    echo "  $0 -L scope.txt      # one in-scope domain per line"
    exit 1
fi

# Parse flags:
#   -u <domain>        a single target domain
#   -L <domains_file>  a file with one in-scope domain per line
while getopts "u:L:" opt; do
    case $opt in
        u) DOMAIN="$OPTARG" ;;
        L) DOMAIN_LIST="$OPTARG" ;;
        *) echo "Invalid option. Usage: $0 -u <domain> | -L <domains_file>"; exit 1 ;;
    esac
done

# Build the list of in-scope domains to process (from -u and/or -L).
TARGETS=()
[ -n "$DOMAIN" ] && TARGETS+=("$DOMAIN")

if [ -n "$DOMAIN_LIST" ]; then
    if [ ! -f "$DOMAIN_LIST" ]; then
        echo "[!] Error: domains file not found: $DOMAIN_LIST"
        exit 1
    fi
    # Read the file line by line, skipping blank lines and #comments.
    # `|| [ -n "$line" ]` keeps the last line when the file has no trailing newline.
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%%#*}"                            # drop #comments (whole-line or inline)
        line="$(printf '%s' "$line" | tr -d '[:space:]')"   # strip whitespace and \r
        [ -z "$line" ] && continue
        TARGETS+=("$line")
    done < "$DOMAIN_LIST"
fi

# Exit if we ended up with no targets.
if [ ${#TARGETS[@]} -eq 0 ]; then
    echo "[!] Error: No domains provided. Use -u <domain> or -L <domains_file>"
    exit 1
fi

# ── Setup ─────────────────────────────────────────────────────────────────────

# All output lands here, one file per target domain (e.g. tesla_com.txt).
OUTPUT_DIR="./sub_recon"
mkdir -p "$OUTPUT_DIR"

# Label for the passive-resources footer further down.
if [ ${#TARGETS[@]} -eq 1 ]; then
    SCOPE_LABEL="${TARGETS[0]}"
else
    SCOPE_LABEL="${#TARGETS[@]} in-scope domains"
fi

# ── Recon routine (runs once per target domain) ───────────────────────────────
# Normalise raw tool output: one lowercase hostname per line, no "*." wildcard
# prefix, no blank lines. Sublist3r sometimes joins hosts with "<BR>".
normalize_subs() {
    awk '{ gsub(/<[Bb][Rr]>/, "\n"); print }' "$@" 2>/dev/null \
        | tr -d '\r' \
        | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^\*\.//' \
        | grep -v '^$'
}

run_recon() {
    local DOMAIN="$1"

    # Bare host for the tools and the filename: strip scheme, path, port and
    # trailing dot ("https://Tesla.com/" -> "tesla.com").
    local HOST
    HOST=$(printf '%s' "$DOMAIN" \
        | sed -E 's#^[a-zA-Z]+://##; s#[/?\#].*$##; s#:[0-9]+$##; s#\.$##' \
        | tr '[:upper:]' '[:lower:]')

    if [ -z "$HOST" ]; then
        echo "[!] Skipping invalid target: $DOMAIN"
        return
    fi

    # Clean domain for filename creation (dots -> _)
    local CLEAN_DOMAIN="${HOST//./_}"

    # Per-domain output file; cleared so we start fresh each run.
    local OUTPUT_FILE="$OUTPUT_DIR/${CLEAN_DOMAIN}.txt"
    > "$OUTPUT_FILE"

    # Each tool writes to its own scratch file so per-tool counts are accurate.
    local TMP_DIR
    TMP_DIR=$(mktemp -d)

    echo ""
    echo "============================================="
    echo "   Subdomain Recon  |  Target: $HOST"
    echo "============================================="
    echo ""

    # ── 1. Subfinder ──────────────────────────────────────────────────────────
    echo "[*] Running subfinder on $HOST ..."
    if command -v subfinder >/dev/null 2>&1; then
        # -d : target domain | -silent : only output subdomains, no noise
        subfinder -d "$HOST" -silent > "$TMP_DIR/subfinder.raw" 2>/dev/null
    else
        echo "[!] subfinder not found on PATH -- skipped. Delete $SETUP_FLAG to reinstall."
    fi
    normalize_subs "$TMP_DIR/subfinder.raw" | sort -u > "$TMP_DIR/subfinder.txt"
    local SUBFINDER_COUNT
    SUBFINDER_COUNT=$(wc -l < "$TMP_DIR/subfinder.txt")
    echo "[+] subfinder found  : $SUBFINDER_COUNT subdomains"
    echo ""

    # ── 2. Assetfinder ────────────────────────────────────────────────────────
    echo "[*] Running assetfinder on $HOST ..."
    if command -v assetfinder >/dev/null 2>&1; then
        # --subs-only : only return subdomains (skip related/wildcard entries)
        assetfinder --subs-only "$HOST" > "$TMP_DIR/assetfinder.raw" 2>/dev/null
    else
        echo "[!] assetfinder not found on PATH -- skipped. Delete $SETUP_FLAG to reinstall."
    fi
    normalize_subs "$TMP_DIR/assetfinder.raw" | sort -u > "$TMP_DIR/assetfinder.txt"
    local ASSETFINDER_COUNT
    ASSETFINDER_COUNT=$(wc -l < "$TMP_DIR/assetfinder.txt")
    echo "[+] assetfinder found: $ASSETFINDER_COUNT subdomains"
    echo ""

    # ── 3. Sublist3r ──────────────────────────────────────────────────────────
    echo "[*] Running sublist3r on $HOST ..."
    if command -v sublist3r >/dev/null 2>&1; then
        # Sublist3r is noisy on stdout; silence it and read results from its -o file.
        sublist3r -d "$HOST" -o "$TMP_DIR/sublist3r.raw" > /dev/null 2>&1
    else
        echo "[!] sublist3r not found on PATH -- skipped. Delete $SETUP_FLAG to reinstall."
    fi
    normalize_subs "$TMP_DIR/sublist3r.raw" | sort -u > "$TMP_DIR/sublist3r.txt"
    local SUBLIST3R_COUNT
    SUBLIST3R_COUNT=$(wc -l < "$TMP_DIR/sublist3r.txt")
    echo "[+] sublist3r found  : $SUBLIST3R_COUNT subdomains"
    echo ""

    # ── Deduplication ─────────────────────────────────────────────────────────
    # All three tools may overlap; sort -u keeps one copy of each subdomain.
    sort -u "$TMP_DIR/subfinder.txt" "$TMP_DIR/assetfinder.txt" "$TMP_DIR/sublist3r.txt" \
        -o "$OUTPUT_FILE"
    rm -rf "$TMP_DIR"   # clean up the scratch files

    # ── Per-domain Summary ────────────────────────────────────────────────────
    local TOTAL_UNIQUE
    TOTAL_UNIQUE=$(wc -l < "$OUTPUT_FILE")
    echo "============================================="
    echo "   Recon Complete!  |  $HOST"
    echo "---------------------------------------------"
    echo "   subfinder    : $SUBFINDER_COUNT"
    echo "   assetfinder  : $ASSETFINDER_COUNT"
    echo "   sublist3r    : $SUBLIST3R_COUNT"
    echo "---------------------------------------------"
    echo "   Total unique subdomains: $TOTAL_UNIQUE"
    echo "   Saved to : $OUTPUT_FILE"
    echo "============================================="
    echo ""
}

# ── Run recon over every in-scope domain ──────────────────────────────────────
for target in "${TARGETS[@]}"; do
    run_recon "$target"
done

# =============================================================================
# passive_refs.sh - Passive Subdomain Reconnaissance Reference Links
# Usage: ./passive_refs.sh -u "varonis.com"
# Prints clickable/copyable URLs pre-filled with your target domain
# =============================================================================

echo ""
echo "============================================================="
echo "   Passive Subdomain Resources  |  Target: $SCOPE_LABEL"
echo "============================================================="
echo ""
echo " Subdomains can also be found online, here are some of the resources preferred by the author:"
echo ""

# ── Core Four that I Personally Use  ──────────────────────────────────────────

# 1. VirusTotal - Passive DNS, crawled URLs, subdomains from AV telemetry
echo " 1. VirusTotal (Passive DNS + AV telemetry)"
echo "    https://www.virustotal.com/"
echo ""
# 2. Hurricane Electric BGP - DNS records, ASN info, reverse DNS
echo " 2. Hurricane Electric BGP (DNS + ASN records)"
echo "    https://bgp.he.net/"
echo ""

# 3. SubdomainFinder c99 - Aggregates multiple passive sources
echo " 3. SubdomainFinder c99 (Multi-source passive lookup)"
echo "    https://subdomainfinder.c99.nl/"
echo ""

# 4. crt.sh - Certificate Transparency logs (very reliable for new subdomains)
echo " 4. crt.sh (Certificate Transparency logs)"
echo "    https://crt.sh/"
echo ""

# ── Footer ────────────────────────────────────────────────────────────────────

echo "=================================================================="
echo "  Tip: crt.sh and VirusTotal are some of the best starting points."
echo "  These 4 are a good starting point for most beginners."
echo "  Users can look for DNS, CT Records for much better OSINT."
echo "=================================================================="
echo ""
