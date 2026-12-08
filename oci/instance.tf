# One Always Free ARM VM: the whole free Ampere A1 allowance (2 OCPU, 12 GB).
data "oci_identity_availability_domains" "this" {
  compartment_id = local.tenancy_ocid
}

data "oci_core_images" "ubuntu" {
  compartment_id           = local.tenancy_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_instance" "vps" {
  compartment_id      = local.tenancy_ocid
  availability_domain = data.oci_identity_availability_domains.this.availability_domains[0].name
  display_name        = "oci-vps"
  shape               = "VM.Standard.A1.Flex"

  shape_config {
    ocpus         = 2
    memory_in_gbs = 12
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = 100 # of the 200 GB free; the rest stays available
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
      package_update: true
      package_upgrade: true
      runcmd:
        - curl -fsSL https://tailscale.com/install.sh | sh
        - tailscale up --authkey=${data.sops_file.secrets.data["tailscale_authkey"]} --ssh --hostname=oci-vps --advertise-tags=tag:vps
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
