# tmux-k9s

A powerful command-line tool for executing commands on multiple Kubernetes pods using tmux sessions with synchronized panes.

## Features

- Connect to Kubernetes pods using context and namespace patterns
- Execute commands across multiple pods simultaneously
- Tmux session management with synchronized panes
- Flexible pod selection with wildcard patterns
- Support for custom commands and pod count distribution

## Installation

```bash
# Clone the repository
git clone <repository-url>
cd tmux-k8s

# Make the script executable and install globally
sudo cp tmux-k9s.sh /usr/local/bin/tmux-k9s
sudo chmod +x /usr/local/bin/tmux-k9s
```

## Usage

```bash
tmux-k9s -c CONTEXT_PATTERN [-n NAMESPACE_PATTERN] [-cmd COMMAND] [-s] [-pc COUNT] POD1 [POD2 ...]
```

### Options

- `-c CONTEXT_PATTERN`: Pattern to match Kubernetes context (required)
- `-n NAMESPACE_PATTERN`: Pattern to match namespace (default: default)
- `-cmd COMMAND`: Command to execute (default: /bin/bash)
- `-s, --sync`: Synchronize panes (send commands to all pods)
- `-pc, --pod-count`: Number of panes to split into (distributes pods across panes)
- `POD1 POD2...`: Pod names or patterns

### Examples

```bash
# Connect to a specific pod in production
tmux-k9s -c prod -n production web-pod-123

# Connect to multiple pods with synchronized panes
tmux-k9s -c staging -n prod -s api-pod worker-pod

# Use wildcard patterns and custom command
tmux-k9s -c dev -cmd /bin/sh -pc 4 -s app-*

# Connect to all pods in a namespace with 6 panes
tmux-k9s -c prod -n production -pc 6 -s
```

## Requirements

- `kubectl` configured with access to your Kubernetes clusters
- `tmux` installed
- Bash shell

## How it works

1. Finds matching Kubernetes context based on pattern
2. Sets the context and optionally finds matching namespace
3. Discovers pods matching the provided patterns
4. Creates tmux session/window with panes for each pod
5. Executes kubectl exec commands in each pane
6. Optionally synchronizes panes for simultaneous command execution

## License

MIT License