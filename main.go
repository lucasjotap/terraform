package main

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/gocql/gocql"
	"github.com/gorilla/mux"
)

// Task represents the structure of our task records.
type Task struct {
	ID          gocql.UUID `json:"id"`
	Title       string     `json:"title"`
	Description string     `json:"description"`
	Status      string     `json:"status"`
	CreatedAt   time.Time  `json:"created_at"`
	UpdatedAt   time.Time  `json:"updated_at"`
}

var session *gocql.Session

func main() {
	var err error
	dbHosts := os.Getenv("DB_HOSTS")
	if dbHosts == "" {
		dbHosts = "127.0.0.1"
	}
	keyspace := os.Getenv("DB_KEYSPACE")
	if keyspace == "" {
		keyspace = "tasks_keyspace"
	}

	cluster := gocql.NewCluster(strings.Split(dbHosts, ",")...)
	cluster.Keyspace = keyspace
	cluster.Consistency = gocql.Quorum
	cluster.Timeout = 20 * time.Second

	// Retry connection
	for i := 0; i < 5; i++ {
		session, err = cluster.CreateSession()
		if err == nil {
			break
		}
		log.Printf("Failed to connect to database. Retrying in 10 seconds... (%v)", err)
		time.Sleep(10 * time.Second)
	}
	if err != nil {
		log.Fatalf("Could not connect to database after retries: %v", err)
	}
	defer session.Close()

	r := mux.NewRouter()
	r.HandleFunc("/health", HealthCheckHandler).Methods("GET")
	r.HandleFunc("/tasks", CreateTaskHandler).Methods("POST")
	r.HandleFunc("/tasks", GetTasksHandler).Methods("GET")
	r.HandleFunc("/tasks/{id}", GetTaskHandler).Methods("GET")
	r.HandleFunc("/tasks/{id}", UpdateTaskHandler).Methods("PUT")
	r.HandleFunc("/tasks/{id}", DeleteTaskHandler).Methods("DELETE")

	log.Println("API server starting on port 8080")
	log.Fatal(http.ListenAndServe(":8080", r))
}

// HealthCheckHandler checks database connectivity.
func HealthCheckHandler(w http.ResponseWriter, r *http.Request) {
	if err := session.Query("SELECT release_version FROM system.local").Exec(); err != nil {
		http.Error(w, "Database connection failed", http.StatusInternalServerError)
		log.Printf("Health check failed: %v", err)
		return
	}
	w.WriteHeader(http.StatusOK)
	fmt.Fprintln(w, "API is healthy, database connection is OK")
}

// CreateTaskHandler creates a new task.
func CreateTaskHandler(w http.ResponseWriter, r *http.Request) {
	var task Task
	if err := json.NewDecoder(r.Body).Decode(&task); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}

	task.ID = gocql.TimeUUID()
	task.CreatedAt = time.Now()
	task.UpdatedAt = time.Now()

	if err := session.Query(`INSERT INTO tasks (id, title, description, status, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)`,
		task.ID, task.Title, task.Description, task.Status, task.CreatedAt, task.UpdatedAt).Exec(); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		log.Printf("Failed to create task: %v", err)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(task)
}

// GetTasksHandler retrieves all tasks, with optional status filtering.
func GetTasksHandler(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	var iter *gocql.Iter
	if status != "" {
		iter = session.Query(`SELECT id, title, description, status, created_at, updated_at FROM tasks WHERE status = ?`, status).Iter()
	} else {
		iter = session.Query(`SELECT id, title, description, status, created_at, updated_at FROM tasks`).Iter()
	}

	var tasks []Task
	var task Task
	for iter.Scan(&task.ID, &task.Title, &task.Description, &task.Status, &task.CreatedAt, &task.UpdatedAt) {
		tasks = append(tasks, task)
	}
	if err := iter.Close(); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		log.Printf("Failed to get tasks: %v", err)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(tasks)
}

// GetTaskHandler retrieves a single task by its ID.
func GetTaskHandler(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	id, err := gocql.ParseUUID(vars["id"])
	if err != nil {
		http.Error(w, "Invalid UUID", http.StatusBadRequest)
		return
	}

	var task Task
	if err := session.Query(`SELECT id, title, description, status, created_at, updated_at FROM tasks WHERE id = ? LIMIT 1`,
		id).Consistency(gocql.One).Scan(&task.ID, &task.Title, &task.Description, &task.Status, &task.CreatedAt, &task.UpdatedAt); err != nil {
		if err == gocql.ErrNotFound {
			http.Error(w, "Task not found", http.StatusNotFound)
		} else {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			log.Printf("Failed to get task: %v", err)
		}
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(task)
}

// UpdateTaskHandler updates an existing task.
func UpdateTaskHandler(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	id, err := gocql.ParseUUID(vars["id"])
	if err != nil {
		http.Error(w, "Invalid UUID", http.StatusBadRequest)
		return
	}

	var task Task
	if err := json.NewDecoder(r.Body).Decode(&task); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}

	task.UpdatedAt = time.Now()

	if err := session.Query(`UPDATE tasks SET title = ?, description = ?, status = ?, updated_at = ? WHERE id = ?`,
		task.Title, task.Description, task.Status, task.UpdatedAt, id).Exec(); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		log.Printf("Failed to update task: %v", err)
		return
	}

	task.ID = id // Ensure the ID from the URL is used
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(task)
}

// DeleteTaskHandler deletes a task.
func DeleteTaskHandler(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	id, err := gocql.ParseUUID(vars["id"])
	if err != nil {
		http.Error(w, "Invalid UUID", http.StatusBadRequest)
		return
	}

	if err := session.Query(`DELETE FROM tasks WHERE id = ?`, id).Exec(); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		log.Printf("Failed to delete task: %v", err)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}
