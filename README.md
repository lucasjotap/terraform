# Distributed Task API System

This project provides a complete, local development environment to learn and experiment with Infrastructure as Code (IaC) and distributed systems concepts. It deploys a 3-node ScyllaDB (a Cassandra-compatible database) cluster and a replicated REST API onto a local Kubernetes cluster (like Docker Desktop or Minikube), all managed by Terraform.

This setup allows you to explore production-like patterns—such as data replication, fault tolerance, and service discovery—without needing a cloud provider account.

## Architecture Diagram

```
+-----------------------------------------------------------------+
|                        Your Local Machine                       |
|                                                                 |
|   +---------------------------------------------------------+   |
|   |                  Kubernetes (Local)                     |   |
|   |                                                         |   |
|   |    +-----------------------------------------------+    |   |
|   |    |         Namespace: distributed-app            |    |   |
|   |    |                                               |    |   |
|   |    |   +------------------+   Load Balancer    +---------+---------+
|   |    |   |   NodePort Svc   |<------------------|   Task API Pod    |
|   |    |   | on Port 30080    | (kube-proxy)     | (Replica 1)     |
|   |    |   +-------^----------+                  +----^----+----^----+
|   |    |           |                                |    |          |
|   |    +-----------|--------------------------------+    |          |
|   |                |   +------------------+              |          |
|   |                |   |   Task API Pod   |              |          |
|   |                |   |  (Replica 2)     |              |          |
|   |                |   +------------------+              |          |
|   |                |   +------------------+              |          |
|   |                |   |   Task API Pod   |              |          |
|   |                |   |  (Replica 3)     |              |          |
|   |                |   +------------------+              |          |
|   |                |                                     |          |
|   |                |  (API Pods connect to all DB nodes) |
|   |                |                                     |          |
|   |    +-----------v-------------------------------------v----------+
|   |    |           |   Headless Service (for discovery)  |          |
|   |    |   +-------+---------+   +---------------+   +---------------+|
|   |    |   | ScyllaDB Pod 0  |---| ScyllaDB Pod 1|---| ScyllaDB Pod 2|--+ (Inter-node gossip)|
|   |    |   | (StatefulSet)   |   | (StatefulSet) |   | (StatefulSet) |  |
|   |    |   +-------+---------+   +-------+-------+   +-------+-------+  |
|   |    |           |                   |                   |          |
|   |    |   +-------v---------+   +-------v-------+   +-------v-------+|
|   |    |   |   PVC 0 (5Gi)   |   |   PVC 1 (5Gi) |   |   PVC 2 (5Gi) |  |
|   |    |   +-----------------+   +---------------+   +---------------+  |
|   |    +--------------------------------------------------------------+|
|   +---------------------------------------------------------+   |
|                                                                 |
+-----------------------------------------------------------------+
```

## Scope of this project

*   **Infrastructure as Code (IaC)**: How to define and manage your entire infrastructure declaratively using Terraform.
*   **Distributed Database Concepts**: Understand data replication, consistency (Quorum), and fault tolerance in a real 3-node cluster.
*   **Kubernetes Patterns**:
    *   **StatefulSets vs. Deployments**: Why stateful services like databases need stable identities and persistent storage.
    *   **Services**: How Kubernetes handles networking, load balancing (NodePort), and service discovery (Headless Services).
    *   **Persistent Volumes**: How to provide stateful pods with persistent storage.
    *   **Health Probes**: Using readiness and liveness probes to build a self-healing system.
*   **Containerization**: Building optimized, multi-stage Docker images.
*   **Service Discovery**: How applications find and communicate with each other inside Kubernetes.

## Prerequisites

Make sure you have the following tools installed:
*   **Docker**: To build and run containers. [Install Docker](https://docs.docker.com/get-docker/)
*   **Kubernetes**: A local Kubernetes cluster. This is included with Docker Desktop. Alternatively, you can use [Minikube](https://minikube.sigs.k8s.io/docs/start/) or [Kind](https://kind.sigs.k8s.io/docs/user/quick-start/).
*   **kubectl**: The Kubernetes command-line tool. [Install kubectl](https://kubernetes.io/docs/tasks/tools/install-kubectl/)
*   **Terraform**: The IaC tool to deploy the infrastructure. [Install Terraform](https://learn.hashicorp.com/tutorials/terraform/install-cli)
*   **Go**: (Optional) Needed only if you want to modify the API code. [Install Go](https://golang.org/doc/install)

## Quick Start (Automated)

The included `setup.sh` script automates the entire deployment process.

```bash
# Make sure the script is executable
chmod +x setup.sh

# Run the script
./setup.sh
```
The script will:
1.  Check for all required prerequisites.
2.  Verify your Kubernetes cluster is running.
3.  Build the API's Docker image.
4.  Load the image into your local cluster (for Minikube/Kind).
5.  Initialize and apply the Terraform configuration.
6.  Wait for all pods to become ready.
7.  Display a success message with the API endpoint and example commands.

## Manual Setup

If you prefer to run the steps manually:

1.  **Build the Docker Image**:
    ```bash
    docker build -t task-api:latest .
    ```

2.  **(For Minikube/Kind)** Load the image into your cluster:
    ```bash
    # If using Minikube
    minikube image load task-api:latest

    # If using Kind
    kind load docker-image task-api:latest
    ```

3.  **Initialize Terraform**:
    ```bash
    terraform init
    ```

4.  **Apply the Infrastructure**:
    ```bash
    terraform apply -auto-approve
    ```

## API Usage Examples

The API will be available at `http://localhost:30080`.

### Health Check
Verify that the API is running and can connect to the database.
```bash
curl http://localhost:30080/health
```

### Create a Task
```bash
curl -X POST http://localhost:30080/tasks \
     -H "Content-Type: application/json" \
     -d 
     {
       "title": "Learn Distributed Systems",
       "description": "Understand replication, consistency, and fault tolerance.",
       "status": "pending"
     }
```

### Get All Tasks
```bash
curl http://localhost:30080/tasks | json_pp
```

### Filter Tasks by Status
```bash
curl "http://localhost:30080/tasks?status=pending" | json_pp
```

### Get a Specific Task
First, get the ID from the "Get All Tasks" command.
```bash
# Replace <TASK_ID> with an actual ID
curl http://localhost:30080/tasks/<TASK_ID> | json_pp
```

### Update a Task
```bash
# Replace <TASK_ID> with an actual ID
curl -X PUT http://localhost:30080/tasks/<TASK_ID> \
     -H "Content-Type: application/json" \
     -d 
     {
       "title": "Master Distributed Systems",
       "description": "I have now mastered replication and fault tolerance.",
       "status": "completed"
     }
```

### Delete a Task
```bash
# Replace <TASK_ID> with an actual ID
curl -X DELETE http://localhost:30080/tasks/<TASK_ID>
```

## Exploration and Learning Exercises

Use these commands to explore the system and observe distributed concepts in action.

### 1. View Kubernetes Resources
See the pods, services, and statefulsets created by Terraform.
```bash
# View all resources in the namespace
kubectl get all -n distributed-app

# View the persistent volume claims
kubectl get pvc -n distributed-app
```

### 2. Check Database Cluster Status
Exec into one of the ScyllaDB pods and check the status of the cluster.
```bash
kubectl exec -it scylla-0 -n distributed-app -- nodetool status
```
You should see all 3 nodes listed with a status of `UN` (Up/Normal).

### 3. Observe Data Replication
- **Create a task** using the `curl` command above.
- **Exec into each database pod** and query the data directly. You should see the same task on all three nodes.

```bash
# Exec into the first node and query
kubectl exec -it scylla-0 -n distributed-app -- cqlsh -e "SELECT * FROM tasks_keyspace.tasks;"

# Exec into the second node and verify
kubectl exec -it scylla-1 -n distributed-app -- cqlsh -e "SELECT * FROM tasks_keyspace.tasks;"

# And the third...
kubectl exec -it scylla-2 -n distributed-app -- cqlsh -e "SELECT * FROM tasks_keyspace.tasks;"
```

### 4. Test Fault Tolerance
Simulate a node failure by deleting one of the ScyllaDB pods.
```bash
kubectl delete pod scylla-1 -n distributed-app
```
- Immediately try to `GET` or `POST` tasks using the API. The requests should still succeed because the API can connect to the other two nodes, and the database can achieve quorum (2 out of 3 nodes).
- Watch as Kubernetes automatically recreates `scylla-1`. Once it's ready, it will rejoin the cluster. Check `nodetool status` again to confirm.

### 5. Scale the API
The API is a stateless deployment and can be scaled easily.
```bash
# Scale up to 5 replicas
kubectl scale deployment task-api --replicas=5 -n distributed-app

# Check the new pods
kubectl get pods -n distributed-app -l app=task-api

# Scale back down
kubectl scale deployment task-api --replicas=3 -n distributed-app
```

## Troubleshooting

*   **Pods are CrashLoopBackOff/Error**: Use `kubectl describe pod <pod-name> -n distributed-app` and `kubectl logs <pod-name> -n distributed-app` to find the root cause.
*   **Terraform `apply` fails**: Read the error message carefully. It's often due to the Kubernetes cluster not being ready or a misconfiguration.
*   **`setup.sh` fails at "Waiting for pods"**: The default timeout is 5 minutes. On a slow machine, database startup can take longer. Check the pod logs (`kubectl logs scylla-0 -n distributed-app`) to see its progress.
*   **Connection Refused to API**: Ensure the NodePort service is running (`kubectl get svc -n distributed-app`). If using Minikube, you might need to run `minikube service task-api-service -n distributed-app --url` to get the correct address.

## Cleanup
To tear down all the resources created by this project, run:
```bash
terraform destroy -auto-approve
```
This will delete the Kubernetes namespace, all services, deployments, and persistent volume claims.

## Next Steps
This project is a great foundation. Here are some ideas to extend it:
- Add **Prometheus/Grafana** for monitoring.
- Implement a **Redis caching layer** to reduce database load.
- Add **JWT authentication** to the API.
- Create a **CI/CD pipeline** (e.g., with GitHub Actions) to automate testing and deployment.
- Simulate a **multi-datacenter setup** in Kubernetes.
- Integrate a **service mesh** like Istio or Linkerd.