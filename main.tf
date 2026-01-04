terraform {
  required_providers {
    kubernetes = {
      source = "hashicorp/kubernetes"
      version = ">= 2.11.0"
    }
  }
}

provider "kubernetes" {
  config_path = "~/.kube/config"
}

variable "namespace" {
  description = "The Kubernetes namespace to deploy all resources into."
  type        = string
  default     = "distributed-app"
}

resource "kubernetes_namespace_v1" "app_ns" {
  metadata {
    name = var.namespace
  }
}

resource "kubernetes_config_map_v1" "db_init" {
  metadata {
    name      = "db-init-script"
    namespace = kubernetes_namespace_v1.app_ns.metadata[0].name
  }

  data = {
    "init.cql" = <<-EOL
      CREATE KEYSPACE IF NOT EXISTS tasks_keyspace
      WITH REPLICATION = { 'class' : 'SimpleStrategy', 'replication_factor' : 3 };

      CREATE TABLE IF NOT EXISTS tasks_keyspace.tasks (
          id UUID PRIMARY KEY,
          title TEXT,
          description TEXT,
          status TEXT,
          created_at TIMESTAMP,
          updated_at TIMESTAMP
      );

      CREATE INDEX IF NOT EXISTS on tasks_keyspace.tasks (status);
    EOL
  }
}

resource "kubernetes_service_v1" "scylla_headless" {
  metadata {
    name      = "scylla-headless"
    namespace = kubernetes_namespace_v1.app_ns.metadata[0].name
  }
  spec {
    selector = {
      app = "scylla"
    }
    cluster_ip = "None"
    port {
      name        = "cql"
      port        = 9042
      target_port = "cql"
    }
  }
}

resource "kubernetes_stateful_set_v1" "scylla" {
  metadata {
    name      = "scylla"
    namespace = kubernetes_namespace_v1.app_ns.metadata[0].name
  }
  spec {
    service_name = kubernetes_service_v1.scylla_headless.metadata[0].name
    replicas     = 3
    selector {
      match_labels = {
        app = "scylla"
      }
    }
    template {
      metadata {
        labels = {
          app = "scylla"
        }
      }
      spec {
        container {
          name  = "scylla"
          image = "scylladb/scylla:5.2"
          command = ["/bin/bash", "-c"]
          args = [
            # The startup script waits for DNS to be ready, then joins the cluster.
            # Using FQDN for seed nodes is crucial for discovery.
            "until nslookup scylla-0.scylla-headless.$(cat /var/run/secrets/kubernetes.io/serviceaccount/namespace).svc.cluster.local; do echo 'Waiting for DNS resolution...'; sleep 5; done && /usr/bin/scylla --seeds scylla-0.scylla-headless.$(cat /var/run/secrets/kubernetes.io/serviceaccount/namespace).svc.cluster.local,scylla-1.scylla-headless.$(cat /var/run/secrets/kubernetes.io/serviceaccount/namespace).svc.cluster.local,scylla-2.scylla-headless.$(cat /var/run/secrets/kubernetes.io/serviceaccount/namespace).svc.cluster.local --smp 1 --memory 1G"
          ]
          port {
            name           = "cql"
            container_port = 9042
          }
          readiness_probe {
            exec {
              # Check if the node is in the 'UN' (Up and Normal) state.
              # cqlsh is a more reliable tool for this than nodetool inside a container.
              command = ["/bin/bash", "-c", "cqlsh -e 'SELECT status FROM system.local' | grep -q 'UN'"]
            }
            initial_delay_seconds = 45 # Increased initial delay
            period_seconds        = 15
          }
          liveness_probe {
            exec {
              command = ["/bin/bash", "-c", "cqlsh -e 'SELECT status FROM system.local' | grep -q 'UN'"]
            }
            initial_delay_seconds = 150 # Increased initial delay
            period_seconds        = 30
          }
          volume_mount {
            name       = "scylla-data"
            mount_path = "/var/lib/scylla"
          }
        }
      }
    }
    volume_claim_template {
      metadata {
        name = "scylla-data"
      }
      spec {
        access_modes = ["ReadWriteOnce"]
        resources {
          requests = {
            storage = "5Gi"
          }
        }
      }
    }
  }
}

resource "kubernetes_job_v1" "db_init_job" {
  metadata {
    name      = "db-init-job"
    namespace = kubernetes_namespace_v1.app_ns.metadata[0].name
  }
  spec {
    template {
      metadata {
        labels = {
          app = "db-init-job"
        }
      }
      spec {
        container {
          name    = "cqlsh"
          image   = "scylladb/scylla:5.2"
          command = ["/bin/bash", "-c"]
          args = [
            # Wait for Scylla to be ready before applying the schema.
            # This is more robust than a fixed sleep timer.
            "until cqlsh -e 'DESCRIBE KEYSPACES' scylla-0.scylla-headless.distributed-app.svc.cluster.local 9042; do echo 'Waiting for Scylla to be available...'; sleep 10; done && cqlsh -f /init.cql/init.cql scylla-0.scylla-headless.distributed-app.svc.cluster.local 9042"
          ]
          volume_mount {
            name       = "init-script"
            mount_path = "/init.cql"
          }
        }
        restart_policy = "OnFailure"
        volume {
          name = "init-script"
          config_map {
            name = kubernetes_config_map_v1.db_init.metadata[0].name
          }
        }
      }
    }
  }
  depends_on = [kubernetes_stateful_set_v1.scylla]
}

resource "kubernetes_deployment_v1" "api" {
  metadata {
    name      = "task-api"
    namespace = kubernetes_namespace_v1.app_ns.metadata[0].name
  }
  spec {
    replicas = 3
    selector {
      match_labels = {
        app = "task-api"
      }
    }
    template {
      metadata {
        labels = {
          app = "task-api"
        }
      }
      spec {
        container {
          name  = "task-api"
          image = "task-api:latest"
          image_pull_policy = "Never" # For local images
          port {
            container_port = 8080
          }
          env {
            name  = "DB_HOSTS"
            value = "scylla-0.scylla-headless,scylla-1.scylla-headless,scylla-2.scylla-headless"
          }
          env {
            name  = "DB_KEYSPACE"
            value = "tasks_keyspace"
          }
          readiness_probe {
            http_get {
              path = "/health"
              port = 8080
            }
            initial_delay_seconds = 5
            period_seconds        = 5
          }
          liveness_probe {
            http_get {
              path = "/health"
              port = 8080
            }
            initial_delay_seconds = 15
            period_seconds        = 10
          }
        }
      }
    }
  }
  depends_on = [kubernetes_job_v1.db_init_job]
}

resource "kubernetes_service_v1" "api_service" {
  metadata {
    name      = "task-api-service"
    namespace = kubernetes_namespace_v1.app_ns.metadata[0].name
  }
  spec {
    selector = {
      app = "task-api"
    }
    type = "NodePort"
    port {
      port        = 8080
      target_port = 8080
      node_port   = 30080
    }
  }
}

output "namespace" {
  value = kubernetes_namespace_v1.app_ns.metadata[0].name
}

output "api_url" {
  value = "http://localhost:30080"
}

output "database_connection" {
  value = "scylla-headless.${kubernetes_namespace_v1.app_ns.metadata[0].name}.svc.cluster.local:9042"
}