# Oracle Cloud VM (Always Free)

One off-site AMD micro VM in Frankfurt (1 GB RAM, 50 GB disk), joined to the
tailnet as `oci-vps` with `tag:vps`. It has no open SSH port: you reach it with
Tailscale SSH. Use it for things that must keep working when home is down; it
runs ntfy (push notifications) for now.

Everything here stays inside Oracle's Always Free allowance. Don't add paid
shapes or extra disks beyond 200 GB in total. Free ARM (A1) capacity was sold
out in all three Frankfurt domains; the micro shape is only offered in AD-3
(`availability_domain_index = 2`). Oracle may reclaim an idle free VM, so keep
a workload on it (memory above 20% of 1 GB).

## One-time setup

1. **API key** (lets OpenTofu sign in; it stays on your Mac):
   Oracle console → profile menu → **User settings** → **Tokens and keys** →
   **API keys** → **Add API key** → *Generate API key pair* → download the
   private key into `~/.oci/` and paste the shown config snippet into
   `~/.oci/config` as the `[DEFAULT]` profile, with `key_file` pointing at
   the downloaded key.

2. **Tailscale auth key** (lets the VM join the tailnet on first boot):
   first apply the policy in `../tailscale` so `tag:vps` exists, then in the
   Tailscale admin console → **Settings** → **Keys** → **Generate auth key**:
   not reusable, expiry 1 day, pre-approved, tags: `tag:vps`.

3. **Secrets file**, encrypted with SOPS (opens your editor):

   ```sh
   sops oci/secrets.sops.yaml
   ```

   ```yaml
   tenancy_ocid: ocid1.tenancy.oc1..   # from the [DEFAULT] block in ~/.oci/config
   tailscale_authkey: tskey-auth-...   # from step 2
   ```

4. **Create it:**

   ```sh
   cd oci
   tofu init
   tofu plan -out tfplan
   tofu apply tfplan
   ```

   *Out of host capacity* or *LimitExceeded* means that shape is not available
   in that availability domain right now: try another with
   `-var availability_domain_index=N`.

5. After a few minutes `oci-vps` appears in the Tailscale admin console.
   Tailscale keeps its DNS off on the VM (`--accept-dns=false`): the tailnet's
   DNS is AdGuard at home, which `tag:vps` cannot reach, so otherwise every
   lookup on the VM would time out.

6. **Configure it** (swap, Docker, ntfy) with Ansible from your Mac:

   ```sh
   cd oci/ansible
   ansible-playbook site.yml
   ```

   It is idempotent: run it again after any change. It needs the Tailscale SSH
   `accept` rule for `tag:vps` in `../tailscale/policy.tf`.

The auth key is single-use: once the VM has joined, it is worthless, and the
VM is not rebuilt when it expires.
