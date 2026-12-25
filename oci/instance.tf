# Always Free AMD micro VMs (1 GB each; the free allowance is 2). The free ARM shape (A1, up to 2 OCPU / 12 GB)
# was sold out in all Frankfurt domains; switch back to it when capacity returns.
data "oci_identity_availability_domains" "this" {
  compartment_id = local.tenancy_ocid
}

data "oci_core_images" "ubuntu" {
  compartment_id           = local.tenancy_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = "VM.Standard.E2.1.Micro"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

variable "availability_domain_index" {
  description = "Frankfurt has 3 availability domains; free capacity differs per domain (the micro shape is only in AD-3)."
  type        = number
  default     = 2
}

locals {
  # Each VM joins the tailnet with its own single-use auth key from secrets.sops.yaml.
  vms = {
    "oci-vps"   = { label = "vps", authkey = "tailscale_authkey" }
    "oci-vps-2" = { label = "vps2", authkey = "tailscale_authkey_2" }
  }
}

# Keeps the running VM when the resource became a for_each.
moved {
  from = oci_core_instance.vps
  to   = oci_core_instance.vps["oci-vps"]
}

resource "oci_core_instance" "vps" {
  for_each = local.vms

  compartment_id      = local.tenancy_ocid
  availability_domain = data.oci_identity_availability_domains.this.availability_domains[var.availability_domain_index].name
  display_name        = each.key
  shape               = "VM.Standard.E2.1.Micro" # fixed size: 1/8 OCPU, 1 GB RAM

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = 50 # of the 200 GB free (47 GB is the minimum)
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.this.id
    assign_public_ip = true # needed for outbound internet; nothing listens on it
    hostname_label   = each.value.label
  }

  # First boot: install Tailscale and join the tailnet. There is no SSH key:
  # access is Tailscale SSH, or the OCI console connection in an emergency.
  metadata = {
    user_data = base64encode(<<-EOT
      #cloud-config
      package_update: false
      package_upgrade: false # a full upgrade can run a 1 GB micro out of memory
      runcmd:
        - curl -fsSL https://tailscale.com/install.sh | sh
        - tailscale up --authkey=${data.sops_file.secrets.data[each.value.authkey]} --ssh --accept-dns=false --hostname=${each.key} --advertise-tags=tag:vps
    EOT
    )
  }

  lifecycle {
    # Newer Ubuntu images and a spent auth key must not rebuild the VM.
    ignore_changes = [source_details[0].source_id, metadata]
  }
}

output "public_ips" {
  value = { for name, vm in oci_core_instance.vps : name => vm.public_ip }
}
