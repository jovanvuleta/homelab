# Signs in with the API key in ~/.oci/config (created by hand, see README);
# the private key never enters this repository.
provider "oci" {
  config_file_profile = "DEFAULT"
  region              = "eu-frankfurt-1" # the account's home region: Always Free resources only exist here
}

# Tenancy OCID and a one-time Tailscale auth key, SOPS-encrypted.
# Not ephemeral: the auth key is baked into the VM's first-boot script, so it
# lands in the (local, gitignored) state. It is single-use and short-lived,
# so it is worthless once the VM has joined the tailnet.
data "sops_file" "secrets" {
  source_file = "${path.module}/secrets.sops.yaml"
}

locals {
  tenancy_ocid = data.sops_file.secrets.data["tenancy_ocid"]
}
