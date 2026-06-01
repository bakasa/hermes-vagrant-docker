#!/usr/bin/env bash
# test-nested-virt.sh — Check if nested virtualization is available
#
# Exit codes:
#   0 — Virtualization is available (KVM device accessible)
#   1 — Virtualization is NOT available
#   2 — Check inconclusive (missing tools)
#
# Options:
#   --quiet    Suppress output, only set exit code
#   --json     Output a JSON summary

set -euo pipefail

QUIET=false
JSON_MODE=false

for arg in "$@"; do
    case "$arg" in
        --quiet) QUIET=true ;;
        --json)  JSON_MODE=true ;;
    esac
done

# ── Checks ───────────────────────────────────────────────────────────────────
KVM_AVAILABLE=false
KVM_READABLE=false
VBOX_AVAILABLE=false
LIBVIRT_AVAILABLE=false
OVERALL=false

# Check /dev/kvm
if [ -e /dev/kvm ]; then
    KVM_AVAILABLE=true
    if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
        KVM_READABLE=true
        OVERALL=true
    fi
fi

# Check VirtualBox kernel module
if lsmod 2>/dev/null | grep -q vboxdrv; then
    VBOX_AVAILABLE=true
fi

# Check libvirt
if virsh list --all &>/dev/null; then
    LIBVIRT_AVAILABLE=true
fi

# If KVM is available, that's sufficient
if [ "$KVM_READABLE" = true ]; then
    OVERALL=true
fi

# ── Output ───────────────────────────────────────────────────────────────────
if $JSON_MODE; then
    cat <<EOF
{
  "kvm_available": ${KVM_AVAILABLE},
  "kvm_readable": ${KVM_READABLE},
  "vbox_module_loaded": ${VBOX_AVAILABLE},
  "libvirt_responsive": ${LIBVIRT_AVAILABLE},
  "virtualization_ready": ${OVERALL},
  "recommendation": "$([ "$OVERALL" = true ] && echo "Run vagrant up as normal" || echo "Use docker-compose fallback (no KVM)")"
}
EOF
    exit $([ "$OVERALL" = true ] && echo 0 || echo 1)
fi

if ! $QUIET; then
    echo ""
    if [ "$OVERALL" = true ]; then
        echo "✅ Nested virtualization is AVAILABLE."
        echo "   VMs should boot successfully with vagrant up."
    else
        echo "❌ Nested virtualization is NOT available."
        echo ""
        if [ "$KVM_AVAILABLE" = true ] && [ "$KVM_READABLE" = false ]; then
            echo "   → /dev/kvm exists but is not accessible. Check container permissions."
            echo "   → Run with: docker run --privileged -v /dev/kvm:/dev/kvm"
        elif [ "$KVM_AVAILABLE" = false ]; then
            echo "   → /dev/kvm does not exist. The host likely lacks virtualization support."
            echo "   → On cloud hosts: nested virt is often disabled (e.g., Railway, Heroku)."
            echo "   → On bare metal: ensure VT-x/AMD-V is enabled in BIOS."
        fi
        echo ""
        echo "   Recommendation: Use docker-compose fallback"
        echo "   → docker run hermes-vagrant fallback"
    fi
    echo ""
fi

$OVERALL
