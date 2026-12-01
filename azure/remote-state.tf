terraform {
  # backend "s3" {
  #   bucket       = "videoengager-tf-state-primary"
  #   key          = "Azure-UAE-Mohre-recording/terraform.tfstate"
  #   region       = "us-west-2"
  #   encrypt      = true
  #   use_lockfile = true
  # }
  backend "local" {
    path = "./states/testrec/terraform.tfstate"   #terraform plan -var-file=var_files/testrec.tfvars
  }
}
