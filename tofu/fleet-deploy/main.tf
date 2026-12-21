# One terraform_data per NixOS host, keyed on its system closure: a changed
# store path replaces the resource, and the replacement's provisioner pushes and
# activates the closure (scripts/deploy-host.sh). An unchanged path is a no-op.
# A failed provisioner taints the resource, so tofu skips its dependents in this
# apply and retries it on the next run. Driven by scripts/fleet-deploy.sh.
#
# k3s servers deploy one at a time per cluster through depends_on; these chains
# must match the AFTER fields in hosts.json:
#   home:     arch -> closet -> nas
#   platform: pite (wg-home link, Mongo probe vantage) -> plat-nyc -> plat-home -> plat-bos

terraform {
  required_version = ">= 1.9.0"
  backend "local" {}
}

variable "closures" {
  type        = map(string)
  description = "host -> system toplevel store path, written by scripts/fleet-deploy.sh"
}

locals {
  hosts  = jsondecode(file("${path.module}/hosts.json"))
  deploy = "${path.module}/../../scripts/deploy-host.sh"
  leaves = { for k, v in local.hosts : k => v if v.GROUP == "leaf" }
}

resource "terraform_data" "office" {
  input            = lookup(var.closures, "office", "")
  triggers_replace = lookup(var.closures, "office", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["office"], { HOST = "office", STORE_PATH = self.input })
  }
}

resource "terraform_data" "leaf" {
  for_each         = local.leaves
  input            = lookup(var.closures, each.key, "")
  triggers_replace = lookup(var.closures, each.key, "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(each.value, { HOST = each.key, STORE_PATH = self.input })
  }
}

# --- home k3s control planes --------------------------------------------------

resource "terraform_data" "arch" {
  input            = lookup(var.closures, "arch", "")
  triggers_replace = lookup(var.closures, "arch", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["arch"], { HOST = "arch", STORE_PATH = self.input })
  }
}

resource "terraform_data" "closet" {
  depends_on       = [terraform_data.arch]
  input            = lookup(var.closures, "closet", "")
  triggers_replace = lookup(var.closures, "closet", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["closet"], { HOST = "closet", STORE_PATH = self.input })
  }
}

resource "terraform_data" "nas" {
  depends_on       = [terraform_data.closet]
  input            = lookup(var.closures, "nas", "")
  triggers_replace = lookup(var.closures, "nas", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["nas"], { HOST = "nas", STORE_PATH = self.input })
  }
}

# --- platform voters, behind pite ----------------------------------------------

resource "terraform_data" "pite" {
  input            = lookup(var.closures, "pite", "")
  triggers_replace = lookup(var.closures, "pite", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["pite"], { HOST = "pite", STORE_PATH = self.input })
  }
}

resource "terraform_data" "plat_nyc" {
  depends_on       = [terraform_data.pite]
  input            = lookup(var.closures, "plat-nyc", "")
  triggers_replace = lookup(var.closures, "plat-nyc", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["plat-nyc"], { HOST = "plat-nyc", STORE_PATH = self.input })
  }
}

resource "terraform_data" "plat_home" {
  depends_on       = [terraform_data.plat_nyc]
  input            = lookup(var.closures, "plat-home", "")
  triggers_replace = lookup(var.closures, "plat-home", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["plat-home"], { HOST = "plat-home", STORE_PATH = self.input })
  }
}

resource "terraform_data" "plat_bos" {
  depends_on       = [terraform_data.plat_home]
  input            = lookup(var.closures, "plat-bos", "")
  triggers_replace = lookup(var.closures, "plat-bos", "")
  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = local.deploy
    environment = merge(local.hosts["plat-bos"], { HOST = "plat-bos", STORE_PATH = self.input })
  }
}
