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
  default = "keepsmith-base-latest"
}

variable "ami_regions" {
  type    = list(string)
  default = ["eu-central-1"]
}

variable "ami_groups" {
  type    = list(string)
  default = ["all"]
}

source "amazon-ebs" "debian" {
  ami_name    = var.ami_name
  ami_groups  = var.ami_groups
  ami_regions = var.ami_regions

  instance_type = "t2.micro"
  region        = "eu-west-1"

  tags = {
    Name = "Keepsmith Base AMI"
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
    ]
    script          = "setup.sh"
    execute_command = "sudo sh -c '{{ .Vars }} {{ .Path }}'"
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}
