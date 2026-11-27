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
    ami_groups      = jsonencode(var.ami_groups)
    product         = "agent"
    environment     = var.environment
    ami_name        = var.ami_name
    build_timestamp = var.build_timestamp
    git_sha         = var.git_sha
    platform        = "linux-amd64"
  }, local.revision_metadata)
}

source "amazon-ebs" "debian" {
  ami_name    = var.ami_name
  ami_groups  = var.ami_groups
  ami_regions = var.ami_regions

  instance_type = "t2.micro"
  region        = "eu-central-1"

  tags = merge(local.build_metadata, {
    Name = "Keepsmith Agent AMI"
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

  provisioner "shell" {
    environment_vars = [
      "HOME=/root",
      "ENVIRONMENT=${var.environment}",
    ]
    script          = "setup.sh"
    execute_command = "sudo sh -c '{{ .Vars }} {{ .Path }}'"
  }

  post-processor "manifest" {
    output      = "manifest.json"
    custom_data = local.build_metadata
  }
}
