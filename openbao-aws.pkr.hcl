packer {
  required_plugins {
    amazon = {
      version = "~> 1"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

locals {
  timestamp = formatdate("YYYYMMDD-hhmm", timestamp())
}

source "amazon-ebs" "debian" {
  ami_name    = "stackforger-alpha-${local.timestamp}"
  ami_groups  = ["all"]
  ami_regions = ["eu-west-1", "eu-west-2", "us-east-1", "us-east-2"]

  instance_type = "t2.micro"
  region        = "eu-west-1"

  source_ami_filter {
    filters = {
      name                = "debian-13-amd64-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["136693071363"]
  }

  ssh_username = "admin"
}

build {
  sources = [
    "source.amazon-ebs.debian"
  ]

  provisioner "file" {
    source      = "bootstrap.sh"
    destination = "/tmp/stackforger-bootstrap"
  }

  provisioner "shell" {
    environment_vars = [
      "HOME=/root",
    ]
    script          = "setup.sh"
    execute_command = "sudo sh -c '{{ .Vars }} {{ .Path }}'"
  }
}
