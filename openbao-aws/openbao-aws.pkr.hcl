packer {
  required_plugins {
    amazon = {
      version = "~> 1"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

variable "ami_name" {
  type    = string
  default = "keepsmith-openbao-latest"
}

variable "ami_regions" {
  type    = list(string)
  default = []
}

variable "ami_groups" {
  type    = list(string)
  default = []
}

variable "environment" {
  type = string

  validation {
    condition     = contains(["development", "staging", "production"], var.environment)
    error_message = "Environment must be one of: development, staging, production."
  }
}

variable "openbao_version" {
  type    = string
  default = "2.5.5"
}

variable "openbao_deb_path" {
  type    = string
  default = "/download/v2.5.5/openbao_2.5.5_linux_amd64.deb"
}

variable "bootstrap_version" {
  type    = string
  default = "latest"
}

variable "openbao_nodectl_version" {
  type    = string
  default = "latest"
}

variable "openbao_auth_aws_plugin_version" {
  type    = string
  default = "v0.1.1"
}

variable "openbao_auth_aws_plugin_sha256" {
  type    = string
  default = "7a77057e62973c1aae6035f52110e3302605a47b622756d954915b7b55eca10c"
}

# Build-time only
variable "crane_version" {
  type    = string
  default = "v0.22.0"
}

# Build-time only
variable "crane_sha256" {
  type    = string
  default = "edb74d53fad9a596860f59d1c5d04a43dfb5f441dc71f57060dd0bf39483c833"
}

source "amazon-ebs" "debian" {
  ami_name    = var.ami_name
  ami_groups  = var.ami_groups
  ami_regions = var.ami_regions

  instance_type = "t2.micro"
  region        = "eu-central-1"

  tags = {
    Name = "Keepsmith OpenBao AMI"
  }

  force_deregister      = true
  force_delete_snapshot = true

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
    source      = "files/"
    destination = "/tmp/"
  }

  provisioner "file" {
    source      = "env-keys/${var.environment}.asc"
    destination = "/tmp/bootstrap.asc"
  }

  provisioner "shell" {
    environment_vars = [
      "HOME=/root",
      "ENVIRONMENT=${var.environment}",
      "OPENBAO_VERSION=${var.openbao_version}",
      "OPENBAO_DEB_PATH=${var.openbao_deb_path}",
      "BOOTSTRAP_VERSION=${var.bootstrap_version}",
      "OPENBAO_NODECTL_VERSION=${var.openbao_nodectl_version}",
      "OPENBAO_AUTH_AWS_PLUGIN_VERSION=${var.openbao_auth_aws_plugin_version}",
      "OPENBAO_AUTH_AWS_PLUGIN_SHA256=${var.openbao_auth_aws_plugin_sha256}",
      "CRANE_VERSION=${var.crane_version}",
      "CRANE_SHA256=${var.crane_sha256}",
    ]
    script          = "setup.sh"
    execute_command = "sudo sh -c '{{ .Vars }} {{ .Path }}'"
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}
