# shellcheck shell=bash
# The test VM: a libvirt user-session guest on VM_HOST, whose SSH port is forwarded to VM_HOST's loopback.

VM_HOST="${VM_HOST:-gobag}"
export VM_NAME=my-cloud-test
VM_PORT=2245
VM_STATE="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)/.vm"

vm_ssh() {
  ssh -i "$VM_STATE/key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o LogLevel=ERROR -o BatchMode=yes -o ConnectTimeout=5 -J "$VM_HOST" -p "$VM_PORT" fedora@127.0.0.1 "$@"
}

# vm_wait [OLD_BOOT_ID]: wait until the VM answers, and has rebooted when OLD_BOOT_ID is given.
vm_wait() {
  local boot
  for _ in $(seq 180); do
    boot=$(vm_ssh cat /proc/sys/kernel/random/boot_id 2>/dev/null </dev/null || true)
    if [ -n "$boot" ] && [ "$boot" != "${1:-}" ]; then return; fi
    sleep 5
  done
  echo "the VM did not come back" >&2
  return 1
}

# vm_delete: delete the VM and its disk, if there is one.
vm_delete() {
  ssh "$VM_HOST" bash -s -- "$VM_NAME" <<'REMOTE'
virsh -q -c qemu:///session destroy "$1" 2>/dev/null
virsh -q -c qemu:///session undefine "$1" --nvram 2>/dev/null
rm -f "$HOME/.cache/my-cloud-vm/$1.qcow2" "$HOME/.cache/my-cloud-vm/$1.seed.iso"
REMOTE
}
