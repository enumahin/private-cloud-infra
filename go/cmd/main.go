// Multi-language lab CLI: LXC/DB management, replication check, failover (multi-AZ aware).
// Run from repo root. DB LXC IDs: db1=101, db2=102, db3=103 (match Proxmox CT IDs).
package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
)

// LXC IDs per DB (set to your Proxmox CT IDs after terraform apply)
var dbLXCIDs = map[string]string{
	"db1": "101", // az1
	"db2": "102", // az2
	"db3": "103", // az3
}

var azToDBs = map[string][]string{
	"az1": {"db1"},
	"az2": {"db2"},
	"az3": {"db3"},
}

func runCommand(cmd string, args ...string) error {
	c := exec.Command(cmd, args...)
	c.Stdout = os.Stdout
	c.Stderr = os.Stderr
	return c.Run()
}

func runCommandOutput(cmd string, args ...string) (string, error) {
	out, err := exec.Command(cmd, args...).Output()
	return string(out), err
}

func repoRoot() string {
	// Assume binary runs from repo root, or find via cwd
	dir, _ := os.Getwd()
	return dir
}

func main() {
	if len(os.Args) < 2 {
		printUsage()
		os.Exit(1)
	}

	switch os.Args[1] {
	case "db":
		runDBCmd(os.Args[2:])
	case "replication":
		runReplicationCmd(os.Args[2:])
	case "az":
		runAZCmd(os.Args[2:])
	default:
		printUsage()
		os.Exit(1)
	}
}

func printUsage() {
	fmt.Println("Multi-language lab CLI (multi-AZ)")
	fmt.Println("Usage:")
	fmt.Println("  lab db start [db1|db2|db3|az1|az2|az3|all]  Start DB LXCs")
	fmt.Println("  lab db stop  [db1|db2|db3|az1|az2|az3|all]  Stop DB LXCs")
	fmt.Println("  lab db status                                List DB LXC status")
	fmt.Println("  lab replication check                        Run Python replication check script")
	fmt.Println("  lab az list                                  List resources by AZ")
}

func runDBCmd(args []string) {
	if len(args) < 1 {
		fmt.Println("Usage: lab db <start|stop|status> [db1|db2|db3|az1|az2|az3|all]")
		os.Exit(1)
	}
	action := args[0]
	target := "all"
	if len(args) >= 2 {
		target = args[1]
	} else if action != "status" {
		fmt.Println("Usage: lab db start|stop <db1|db2|db3|az1|az2|az3|all>")
		os.Exit(1)
	}

	var ids []string
	switch target {
	case "all":
		for _, id := range dbLXCIDs {
			ids = append(ids, id)
		}
	case "az1", "az2", "az3":
		for _, db := range azToDBs[target] {
			ids = append(ids, dbLXCIDs[db])
		}
	case "db1", "db2", "db3":
		ids = []string{dbLXCIDs[target]}
	default:
		fmt.Printf("Unknown target: %s\n", target)
		os.Exit(1)
	}

	switch action {
	case "start":
		for _, id := range ids {
			fmt.Printf("Starting LXC %s...\n", id)
			if err := runCommand("pct", "start", id); err != nil {
				fmt.Printf("Error starting %s: %v\n", id, err)
			}
		}
	case "stop":
		for _, id := range ids {
			fmt.Printf("Stopping LXC %s...\n", id)
			if err := runCommand("pct", "stop", id); err != nil {
				fmt.Printf("Error stopping %s: %v\n", id, err)
			}
		}
	case "status":
		for db, id := range dbLXCIDs {
			out, err := runCommandOutput("pct", "status", id)
			if err != nil {
				fmt.Printf("%s (LXC %s): error %v\n", db, id, err)
			} else {
				fmt.Printf("%s (LXC %s): %s", db, id, out)
			}
		}
	default:
		fmt.Printf("Unknown action: %s\n", action)
		os.Exit(1)
	}
}

func runReplicationCmd(args []string) {
	if len(args) < 1 || args[0] != "check" {
		fmt.Println("Usage: lab replication check")
		os.Exit(1)
	}
	root := repoRoot()
	script := filepath.Join(root, "python", "check_db_replication.py")
	fmt.Println("Checking replication status...")
	if err := runCommand("python3", script); err != nil {
		fmt.Printf("Error: %v\n", err)
		os.Exit(1)
	}
}

func runAZCmd(args []string) {
	if len(args) < 1 || args[0] != "list" {
		fmt.Println("Usage: lab az list")
		os.Exit(1)
	}
	fmt.Println("AZ1: k8s-master, k8s-worker1, ci-cd, db1")
	fmt.Println("AZ2: k8s-worker2, observability, db2")
	fmt.Println("AZ3: db3")
}
