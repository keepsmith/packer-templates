# SPDX-License-Identifier: MPL-2.0

packer {
  required_plugins {
    amazon = {
      version = "~> 1"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

variable "ami_name" {
  type = string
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

variable "software_version" {
  type = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+(-[a-zA-Z0-9]+([.-][a-zA-Z0-9]+)*)?$", var.software_version))
    error_message = "Software version must be a release version without a leading v, e.g. 2.7.1."
  }
}

variable "openbao_deb_path" {
  type    = string
  default = ""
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

variable "openbao_kms_aws_plugin_version" {
  type    = string
  default = "v0.1.0"
}

variable "openbao_kms_aws_plugin_sha256" {
  type    = string
  default = "fa332cf1863a948d4b166ed9acb7da1608fb1dffbde4425626d787424fda5a05"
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

variable "build_timestamp" {
  type = string
}

variable "git_sha" {
  type = string
}

variable "image_revision" {
  type    = string
  default = ""
}

locals {
  revision_metadata = var.image_revision == "" ? {} : { image_revision = var.image_revision }

  build_metadata = merge({
    ami_groups                      = jsonencode(var.ami_groups)
    product                         = "openbao"
    environment                     = var.environment
    ami_name                        = var.ami_name
    build_timestamp                 = var.build_timestamp
    git_sha                         = var.git_sha
    platform                        = "linux-amd64"
    software_version                = var.software_version
    bootstrap_version               = var.bootstrap_version
    openbao_nodectl_version         = var.openbao_nodectl_version
    openbao_auth_aws_plugin_version = var.openbao_auth_aws_plugin_version
    openbao_auth_aws_plugin_sha256  = var.openbao_auth_aws_plugin_sha256
    openbao_kms_aws_plugin_version  = var.openbao_kms_aws_plugin_version
    openbao_kms_aws_plugin_sha256   = var.openbao_kms_aws_plugin_sha256
    openbao_deb_path                = local.openbao_deb_path
  }, local.revision_metadata)
  openbao_deb_path = var.openbao_deb_path != "" ? var.openbao_deb_path : "/download/v${var.software_version}/openbao_${var.software_version}_linux_amd64.deb"
}

source "amazon-ebs" "debian" {
  ami_name    = var.ami_name
  ami_groups  = var.ami_groups
  ami_regions = var.ami_regions

  instance_type = "t2.micro"
  region        = "eu-central-1"

  tags = merge(local.build_metadata, {
    Name = "Keepsmith OpenBao AMI"
  })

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
      "OPENBAO_VERSION=${var.software_version}",
      "OPENBAO_DEB_PATH=${local.openbao_deb_path}",
      "BOOTSTRAP_VERSION=${var.bootstrap_version}",
      "OPENBAO_NODECTL_VERSION=${var.openbao_nodectl_version}",
      "OPENBAO_AUTH_AWS_PLUGIN_VERSION=${var.openbao_auth_aws_plugin_version}",
      "OPENBAO_AUTH_AWS_PLUGIN_SHA256=${var.openbao_auth_aws_plugin_sha256}",
      "OPENBAO_KMS_AWS_PLUGIN_VERSION=${var.openbao_kms_aws_plugin_version}",
      "OPENBAO_KMS_AWS_PLUGIN_SHA256=${var.openbao_kms_aws_plugin_sha256}",
      "CRANE_VERSION=${var.crane_version}",
      "CRANE_SHA256=${var.crane_sha256}",
    ]
    script          = "setup.sh"
    execute_command = "sudo sh -c '{{ .Vars }} {{ .Path }}'"
  }

  post-processor "manifest" {
    output      = "manifest.json"
    custom_data = local.build_metadata
  }
}
