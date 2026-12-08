# A private network with internet access and no open inbound ports: the VM
# is reached over Tailscale, which only needs outbound connections.
resource "oci_core_vcn" "this" {
  compartment_id = local.tenancy_ocid
  display_name   = "homelab"
  cidr_blocks    = ["10.20.0.0/16"] # clear of the home LAN and the cluster's ranges
  dns_label      = "homelab"
}

resource "oci_core_internet_gateway" "this" {
  compartment_id = local.tenancy_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "homelab"
}

resource "oci_core_route_table" "this" {
  compartment_id = local.tenancy_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "homelab"

  route_rules {
    destination       = "0.0.0.0/0"
    network_entity_id = oci_core_internet_gateway.this.id
  }
}

resource "oci_core_security_list" "this" {
  compartment_id = local.tenancy_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "homelab"

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }

  # Tailscale's direct-connection port; without it traffic still flows,
  # just through Tailscale's relays.
  ingress_security_rules {
    source   = "0.0.0.0/0"
    protocol = "17" # UDP
    udp_options {
      min = 41641
      max = 41641
    }
  }

  # Path MTU discovery ("fragmentation needed"), which OCI recommends keeping.
  ingress_security_rules {
    source   = "0.0.0.0/0"
    protocol = "1" # ICMP
    icmp_options {
      type = 3
      code = 4
    }
  }
}

resource "oci_core_subnet" "this" {
  compartment_id    = local.tenancy_ocid
  vcn_id            = oci_core_vcn.this.id
  display_name      = "homelab"
  cidr_block        = "10.20.1.0/24"
  dns_label         = "public"
  route_table_id    = oci_core_route_table.this.id
  security_list_ids = [oci_core_security_list.this.id]
}
