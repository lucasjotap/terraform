#!/bin/bash

# Exit immediately if a command exits with a non-zero status.
set -e

# --- Helper Functions ---
function check_command() {
  if ! command -v "$1" &> /dev/null; then
    echo "Error: $1 is not installed. Please install it and try again."
    exit 1
  fi
}

function wait_for_pods() {
  echo "Waiting for all pods in namespace '$1' to be ready..."
  # Wait for all pods to be in the 'Running' or 'Succeeded' state.
  # This can take a few minutes, especially for the database.
  kubectl wait --for=condition=Ready pod --all -n "$1" --timeout=5m || \
  (echo "Error: Timed out waiting for pods to become ready." && \
   echo "--- Pod Status ---" && kubectl get pods -n "$1" && \
   echo "--- Pod Events ---" && kubectl get events -n "$1" && exit 1)
   
  # Specifically wait for the db-init-job to complete
  echo "Waiting for database initialization job to complete..."
  kubectl wait --for=condition=complete job/db-init-job -n "$1" --timeout=2m || \
  (echo "Error: Timed out waiting for database initialization job." && \
  echo "--- Job Status ---" && kubectl get job db-init-job -n "$1" -o yaml && \
  echo "--- Job Pod Logs ---" && kubectl logs job/db-init-job -n "$1" && exit 1)
}


# --- Main Script ---
echo "--- 1. Checking Prerequisites ---"
check_command "docker"
check_command "kubectl"
check_command "terraform"
echo "All prerequisites are installed."

echo -e "\n--- 2. Verifying Kubernetes Cluster ---"
if ! kubectl cluster-info &> /dev/null; then
  echo "Error: Kubernetes cluster is not running or not configured correctly."
  echo "Please start Docker Desktop, Minikube, or your local Kubernetes cluster."
  exit 1
fi
echo "Kubernetes cluster is running."

echo -e "\n--- 3. Building API Docker Image ---"
docker build -t task-api:latest .
echo "Docker image 'task-api:latest' built successfully."

echo -e "\n--- 4. Loading Docker Image into Cluster (if needed) ---"
# This step is often needed for Minikube or Kind to use local images.
# Docker Desktop for Mac/Windows integrates this automatically.
KUBE_CONTEXT=$(kubectl config current-context)
if [[ "$KUBE_CONTEXT" == "minikube" ]]; then
  echo "Minikube context detected. Loading image..."
  minikube image load task-api:latest
elif [[ "$KUBE_CONTEXT" == "kind-"* ]]; then
  echo "Kind context detected. Loading image..."
  kind load docker-image task-api:latest
else
  echo "Assuming Docker Desktop or similar; skipping explicit image load."
fi

echo -e "\n--- 5. Initializing Terraform ---"
terraform init
echo "Terraform initialized."

echo -e "\n--- 6. Destroying Existing Resources (if any) ---"
terraform destroy -auto-approve
echo "Existing resources destroyed."

echo -e "\n--- 7. Applying Terraform Configuration ---"
# Use -auto-approve to avoid interactive prompts
terraform apply -auto-approve
echo "Terraform configuration applied."

echo -e "\n--- 8. Waiting for Pods to Get Ready ---"
NAMESPACE="distributed-app"
wait_for_pods "$NAMESPACE"

echo -e "\n--- ✅ Deployment Successful! ---"
echo "Your distributed task system is ready."
echo -e "\n--- Useful Information ---"
echo "Kubernetes Namespace: $NAMESPACE"
echo "API Endpoint: http://localhost:30080"
echo -e "\n--- Example API Commands ---"
echo 'Create a task:
curl -X POST http://localhost:30080/tasks -H "Content-Type: application/json" -d '\''{
  "title": "Learn Distributed Systems",
  "description": "Understand replication and fault tolerance",
  "status": "pending"
}'\'''

echo -e '\n\nGet all tasks:
curl http://localhost:30080/tasks'

echo -e '\n\nHealth Check:
curl http://localhost:30080/health'

echo -e "\n\n--- To Clean Up Resources ---"
echo "Run: terraform destroy"