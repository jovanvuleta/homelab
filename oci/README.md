# Oracle Cloud VM (Always Free)

One off-site ARM VM in Frankfurt (2 OCPU, 12 GB RAM, 100 GB disk), joined to
the tailnet as `oci-vps` with `tag:vps`. It has no open SSH port: you reach it
with Tailscale SSH. Use it for things that must keep working when home is
down, such as uptime checks of the homelab from outside.

Everything here stays inside Oracle's Always Free allowance. Don't add paid
shapes or extra disks beyond 200 GB in total.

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

   If Oracle reports *Out of host capacity*, free ARM VMs are sold out in
   that availability domain right now: try again later.

5. After a few minutes `oci-vps` appears in the Tailscale admin console:
   `ssh root@oci-vps` (Tailscale asks you to re-authenticate in the browser).

The auth key is single-use: once the VM has joined, it is worthless, and the
VM is not rebuilt when it expires.
