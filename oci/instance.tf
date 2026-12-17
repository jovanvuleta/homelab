# One Always Free AMD micro VM (1 GB). The free ARM shape (A1, up to 2 OCPU / 12 GB)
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

resource "oci_core_instance" "vps" {
  compartment_id      = local.tenancy_ocid
  availability_domain = data.oci_identity_availability_domains.this.availability_domains[var.availability_domain_index].name
  display_name        = "oci-vps"
  shape               = "VM.Standard.E2.1.Micro" # fixed size: 1/8 OCPU, 1 GB RAM

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = 50 # of the 200 GB free (47 GB is the minimum)
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.this.id
    assign_public_ip = true # needed for outbound internet; nothing listens on it
    hostname_label   = "vps"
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
        - tailscale up --authkey=${data.sops_file.secrets.data["tailscale_authkey"]} --ssh --accept-dns=false --hostname=oci-vps --advertise-tags=tag:vps
    EOT
    )
  }

  lifecycle {
    # Newer Ubuntu images and a spent auth key must not rebuild the VM.
    ignore_changes = [source_details[0].source_id, metadata]
  }
}

output "public_ip" {
  value = oci_core_instance.vps.public_ip
}
