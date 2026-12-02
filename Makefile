.DEFAULT_GOAL := help
ENV ?= test
REGISTRY ?= ghcr.io/sheakimran/eks-istio-data-platform
VERSION ?= 1.0.0
TF_DIR := terraform/envs/$(ENV)
SERVICES := api-gateway auth-service catalog-service cart-service order-service payment-service \
            inventory-service shipping-service notification-service analytics-service search-service admin-service

.PHONY: help
help: ## Show this help
	@grep -E "^[a-zA-Z_-]+:.*?## " $(MAKEFILE_LIST) | awk "BEGIN {FS = \":.*?## \"} {printf \"  %-20s %s\\n\", \$$1, \$$2}"

.PHONY: bootstrap
bootstrap: ## Create S3 state bucket, DynamoDB lock table and KMS key
	cd terraform/bootstrap && terraform init && terraform apply

.PHONY: init
init: ## terraform init for the selected environment
	cd $(TF_DIR) && terraform init -backend-config=backend.hcl

.PHONY: plan
plan: ## terraform plan for the selected environment
	cd $(TF_DIR) && terraform plan -out=tfplan

.PHONY: apply
apply: ## terraform apply for the selected environment
	cd $(TF_DIR) && terraform apply tfplan

.PHONY: destroy
destroy: ## terraform destroy for the selected environment
	cd $(TF_DIR) && terraform destroy

.PHONY: fmt
fmt: ## Format Terraform code
	terraform fmt -recursive terraform

.PHONY: validate
validate: ## Validate every Terraform environment
	@for env in test staging prod; do \
	  echo ">> $$env"; \
	  (cd terraform/envs/$$env && terraform init -backend=false -input=false >/dev/null && terraform validate); \
	done

.PHONY: test
test: ## Run the Python service tests
	pytest

.PHONY: lint
lint: ## Lint Helm chart, Kustomize overlays and Kubernetes manifests
	helm lint charts/microservice
	@for env in test staging prod; do kustomize build gitops/envs/$$env >/dev/null && echo "kustomize $$env ok"; done

.PHONY: kubeconfig
kubeconfig: ## Point kubectl at the selected environment
	aws eks update-kubeconfig --name eks-istio-data-platform-$(ENV) --region us-east-1

.PHONY: argocd
argocd: ## Install Argo CD and the root app for the selected environment
	./argocd/install/install.sh $(ENV)

.PHONY: docker
docker: ## Build a single service image, e.g. make docker SERVICE=order-service
	docker build -f services/$(SERVICE)/Dockerfile --build-arg SERVICE=$(SERVICE) -t $(REGISTRY)/$(SERVICE):$(VERSION) .

.PHONY: docker-all
docker-all: ## Build every service image
	@for svc in $(SERVICES); do $(MAKE) docker SERVICE=$$svc; done

.PHONY: db-tunnel
db-tunnel: ## Forward orders DB through the SSM bastion, usage: make db-tunnel HOST=... INSTANCE_ID=...
	aws ssm start-session --target $(INSTANCE_ID) \
	  --document-name AWS-StartPortForwardingSessionToRemoteHost \
	  --parameters "{\"host\":[\"$(HOST)\"],\"portNumber\":[\"5432\"],\"localPortNumber\":[\"5432\"]}"

