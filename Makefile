# include .env

PACKER_VARS  := packer/var.packer.pkrvars
CLUSTER_VARS := terraform/cluster/var.cluster.auto.tfvars
SERVICE_VARS := terraform/services/var.services.auto.tfvars \
                terraform/services/var.consul_kv.auto.tfvars \
                terraform/services/var.nomad_jobs.auto.tfvars \
                terraform/services/var.nomad_vars.auto.tfvars \
                terraform/services/var.volumes.auto.tfvars

help:##..................Show the help
	@e=cho ""
	@fgrep -h "##" $(MAKEFILE_LIST) | fgrep -v fgrep | sed -e 's/\\$$//' | sed -e 's/##//' | sed 's/^/    /'
	@echo ""

	
.PHONY: format
format:##................Format both terraform and nomad job files
	cd terraform/cluster && terraform fmt -recursive -write
	cd terraform/services && terraform fmt -recursive -write
	cd terraform/services/nomad_jobs && nomad fmt -recursive -write

.PHONY: generate-vars
generate-vars:##.......Generate skeleton tfvars templates from the project
	@bash scripts/generate-vars.sh

.PHONY: encrypt-vars
encrypt-vars:##..........Encrypt tfvars on disk
	@for f in $(PACKER_VARS) $(CLUSTER_VARS) $(SERVICE_VARS); do sops -e -i $$f; done

.PHONY: decrypt-vars
decrypt-vars:##..........Decrypt tfvars on disk
	@for f in $(PACKER_VARS) $(CLUSTER_VARS) $(SERVICE_VARS); do sops -d -i $$f; done

.PHONY: init-cluster
init-cluster:##..........Initialize terraform for the cluster
	cd terraform/cluster && terraform init

.PHONY: init-upgrade-cluster
init-upgrade-cluster:##. Upgrade terraform with the latest providers
	cd terraform/cluster && terraform init -upgrade

.PHONY: init-services
init-services:##.........Initialize terraform for services
	cd terraform/services && terraform init

.PHONY: init-upgrade-services
init-upgrade-services:## Upgrade terraform with the latest providers
	cd terraform/services && terraform init -upgrade

.PHONY: plan-cluster
plan-cluster:##..........Create a terraform execution plan for the cluster
	cd terraform/cluster && terraform plan

.PHONY: deploy-cluster
deploy-cluster:##.........Execute a terraform plan for the cluster
	cd terraform/cluster && terraform apply --auto-approve

.PHONY: destroy-cluster
destroy-services:##......Destroy the cluser
	cd terraform/cluster && terraform destroy --auto-approve		

.PHONY: plan-services
plan-services:##.........Create a terraform execution plan for the services
	cd terraform/services && terraform plan

.PHONY: deploy-services
deploy-services:##........Deploy all Nomad job groups sequentially
	cd terraform/services && terraform apply --auto-approve

.PHONY: destroy-services
destroy-services:##......Destroy all Nomad services managed by Terraform
	cd terraform/services && terraform destroy --auto-approve	

.PHONY: build-base-%
build-base-%:##..........Build the base image (build-base-debian | build-base-ubuntu)
	cd packer/$*-base && packer build -var-file=../var.$*.pkrvars.hcl .

.PHONY: build-manager-%
build-manager-%:##.......Build the manager image (build-manager-debian | -ubuntu)
	cd packer/manager && packer build -var-file=../var.$*.pkrvars.hcl .

.PHONY: build-worker-%
build-worker-%:##........Build the worker image (build-worker-debian | -ubuntu)
	cd packer/worker && packer build -var-file=../var.$*.pkrvars.hcl .

.PHONY: build-all-%
build-all-%:##...........Build base, manager and worker in order (build-all-debian | -ubuntu)
	$(MAKE) build-base-$* build-manager-$* build-worker-$*
