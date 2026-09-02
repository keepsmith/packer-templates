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
  default = "keepsmith-agent-base-latest"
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

source "amazon-ebs" "debian" {
  ami_name    = var.ami_name
  ami_groups  = var.ami_groups
  ami_regions = var.ami_regions

  instance_type = "t2.micro"
  region        = "eu-central-1"

  tags = {
    Name = "Keepsmith Agent AMI"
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

  provisioner "shell" {
    environment_vars = [
      "HOME=/root",
      "ENVIRONMENT=${var.environment}",
    ]
    script          = "setup.sh"
    execute_command = "sudo sh -c '{{ .Vars }} {{ .Path }}'"
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}
