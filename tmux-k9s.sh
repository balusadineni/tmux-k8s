#!/bin/bash

set -e

CONTEXT_PATTERN=""
NAMESPACE="default"
PODS=()
COMMAND="/bin/bash"
SYNC_PANES=false
POD_COUNT=""

usage() {
  echo "Usage: $0 -c CONTEXT_PATTERN [-n NAMESPACE_PATTERN] [-cmd COMMAND] [-s] [-pc COUNT] POD1 [POD2 ...]"
  echo "  -c CONTEXT_PATTERN      Pattern to match Kubernetes context"
  echo "  -n NAMESPACE_PATTERN    Pattern to match namespace (default: default)"
  echo "  -cmd COMMAND            Command to execute (default: /bin/bash)"
  echo "  -s, --sync              Synchronize panes (send commands to all pods)"
  echo "  -pc, --pod-count        Number of panes to split into (distributes pods across panes)"
  echo "  POD1 POD2...            Pod names or patterns"
  echo ""
  echo "Examples:"
  echo "  $0 -c prod -n production web-pod-123"
  echo "  $0 -c staging -n prod -s api-pod worker-pod"
  echo "  $0 -c dev -cmd /bin/sh -pc 4 -s app-*"
  exit 1
}

get_contexts() {
  kubectl config get-contexts -o name 2>/dev/null || true
}

find_matching_context() {
  local pattern="$1"
  local available_contexts

  available_contexts=$(get_contexts)

  if [[ -z "$available_contexts" ]]; then
    echo "Error: No Kubernetes contexts found" >&2
    exit 1
  fi

  local matching_contexts
  matching_contexts=$(echo "$available_contexts" | grep -i "$pattern" || true)

  if [[ -z "$matching_contexts" ]]; then
    echo "Error: No contexts found matching pattern '$pattern'" >&2
    exit 1
  fi

  local context_count
  context_count=$(echo "$matching_contexts" | wc -l)

  if [[ $context_count -eq 1 ]]; then
    echo "$matching_contexts"
  else
    echo "Multiple contexts match pattern '$pattern':" >&2
    echo "$matching_contexts" | sed 's/^/  /' >&2
    echo "" >&2
    echo "Please be more specific with your pattern." >&2
    exit 1
  fi
}

set_context() {
  local context="$1"
  echo "Using context: $context"
  kubectl config use-context "$context"
}

get_namespaces() {
  kubectl get namespaces --no-headers -o custom-columns=":metadata.name" 2>/dev/null || true
}

find_matching_namespace() {
  local pattern="$1"
  local available_namespaces

  available_namespaces=$(get_namespaces)

  if [[ -z "$available_namespaces" ]]; then
    echo "Error: No namespaces found" >&2
    exit 1
  fi

  local matching_namespaces
  matching_namespaces=$(echo "$available_namespaces" | grep -i "$pattern" || true)

  if [[ -z "$matching_namespaces" ]]; then
    echo "Error: No namespaces found matching pattern '$pattern'" >&2
    exit 1
  fi

  local namespace_count
  namespace_count=$(echo "$matching_namespaces" | wc -l)

  if [[ $namespace_count -eq 1 ]]; then
    echo "$matching_namespaces"
  else
    echo "Multiple namespaces match pattern '$pattern':" >&2
    echo "$matching_namespaces" | sed 's/^/  /' >&2
    echo "" >&2
    echo "Please be more specific with your pattern." >&2
    exit 1
  fi
}

set_namespace() {
  local namespace="$1"
  echo "Using namespace: $namespace"
  kubectl config set-context --current --namespace="$namespace"
}

get_pods() {
  local namespace="$1"
  kubectl get pods -n "$namespace" --no-headers -o custom-columns=":metadata.name" 2>/dev/null || true
}

find_matching_pods() {
  local namespace="$1"
  local pattern="$2"

  local all_pods
  all_pods=$(get_pods "$namespace")

  if [[ "$pattern" == *"*"* ]]; then
    # Convert shell glob to regex
    local regex_pattern="${pattern//\*/.*}"
    echo "$all_pods" | grep -E "^${regex_pattern}$" || true
  else
    # Check if exact pod name exists first
    if echo "$all_pods" | grep -q "^${pattern}$"; then
      echo "$pattern"
    else
      # If exact match fails, try partial match (contains pattern)
      echo "$all_pods" | grep "$pattern" || true
    fi
  fi
}

while [[ $# -gt 0 ]]; do
  case $1 in
  -c | --context)
    CONTEXT_PATTERN="$2"
    shift 2
    ;;
  -n | --namespace)
    NAMESPACE="$2"
    shift 2
    ;;
  -cmd | --command)
    COMMAND="$2"
    shift 2
    ;;
  -s | --sync)
    SYNC_PANES=true
    shift
    ;;
  -pc | --pod-count)
    POD_COUNT="$2"
    shift 2
    ;;
  -h | --help)
    usage
    ;;
  -*)
    echo "Unknown option $1"
    usage
    ;;
  *)
    PODS+=("$1")
    shift
    ;;
  esac
done

if [[ -z "$CONTEXT_PATTERN" ]]; then
  echo "Error: Context pattern is required"
  usage
fi

echo "Finding matching context for pattern: $CONTEXT_PATTERN"
CONTEXT=$(find_matching_context "$CONTEXT_PATTERN")
set_context "$CONTEXT"

if [[ "$NAMESPACE" != "default" ]]; then
  echo "Finding matching namespace for pattern: $NAMESPACE"
  NAMESPACE=$(find_matching_namespace "$NAMESPACE")
  set_namespace "$NAMESPACE"
fi

# Get tmux session info
CURRENT_SESSION=$(tmux display-message -p '#S' 2>/dev/null || echo "")
if [[ -z "$CURRENT_SESSION" ]]; then
  SESSION_NAME="k8s-exec-$(date +%s)"
  tmux new-session -d -s "$SESSION_NAME"
else
  SESSION_NAME="$CURRENT_SESSION"
fi

if [[ ${#PODS[@]} -eq 0 ]]; then
  first_pod=$(get_pods "$NAMESPACE" | head -1)

  if [[ -z "$first_pod" ]]; then
    echo "Error: No pods found in namespace '$NAMESPACE'"
    exit 1
  fi

  PODS=("$first_pod")
fi

ALL_PODS=()

# Collect all pods first
for pod_pattern in "${PODS[@]}"; do
  matching_pods=$(find_matching_pods "$NAMESPACE" "$pod_pattern")

  if [[ -z "$matching_pods" ]]; then
    echo "Warning: No pods found matching '$pod_pattern'"
    continue
  fi

  while read -r pod; do
    [[ -z "$pod" ]] && continue
    ALL_PODS+=("$pod")
  done <<<"$matching_pods"
done

if [[ ${#ALL_PODS[@]} -eq 0 ]]; then
  echo "Error: No pods found"
  exit 1
fi

if [[ -n "$POD_COUNT" ]]; then
  # POD COUNT SPECIFIED - Get all pods and use split panes approach
  all_namespace_pods=$(get_pods "$NAMESPACE")

  if [[ -z "$all_namespace_pods" ]]; then
    echo "Error: No pods found in namespace '$NAMESPACE'"
    exit 1
  fi

  # Convert to array and use all pods
  IFS=$'\n' read -d '' -r -a ALL_PODS <<<"$all_namespace_pods" || true

  # Limit ALL_PODS to the specified count
  if [[ ${#ALL_PODS[@]} -gt $POD_COUNT ]]; then
    ALL_PODS=("${ALL_PODS[@]:0:$POD_COUNT}")
  fi

  # Create window with first pod command directly
  if [[ -z "$CURRENT_SESSION" ]]; then
    # New session - rename window 0 and run first pod command
    tmux rename-window -t "$SESSION_NAME:0" "$NAMESPACE"
    tmux send-keys -t "$SESSION_NAME:0" "kubectl exec -it -n $NAMESPACE ${ALL_PODS[0]} -- $COMMAND" C-m
    window_target="$SESSION_NAME:0"
  else
    # Existing session - create new window with first pod command
    new_window_index=$(tmux new-window -t "$SESSION_NAME" -n "$NAMESPACE" -P -F "#{window_index}" "kubectl exec -it -n $NAMESPACE ${ALL_PODS[0]} -- $COMMAND")
    window_target="$SESSION_NAME:$new_window_index"
  fi

  # Create additional panes and run kubectl exec directly in each
  for ((i = 1; i < ${#ALL_PODS[@]}; i++)); do
    pod="${ALL_PODS[$i]}"
    tmux split-window -t "$window_target" -h "kubectl exec -it -n $NAMESPACE $pod -- $COMMAND"
  done

  # Apply layout after all panes are created
  if [[ ${#ALL_PODS[@]} -gt 1 ]]; then
    tmux select-layout -t "$window_target" tiled
  fi

else
  # NO POD COUNT - Create single window directly into first pod
  if [[ -z "$CURRENT_SESSION" ]]; then
    # New session - rename window 0 and run command
    tmux rename-window -t "$SESSION_NAME:0" "$NAMESPACE"
    tmux send-keys -t "$SESSION_NAME:0" "kubectl exec -it -n $NAMESPACE ${ALL_PODS[0]} -- $COMMAND" C-m
    window_target="$SESSION_NAME:0"
  else
    # Existing session - create new window with pod command directly
    new_window_index=$(tmux new-window -t "$SESSION_NAME" -n "$NAMESPACE" -P -F "#{window_index}" "kubectl exec -it -n $NAMESPACE ${ALL_PODS[0]} -- $COMMAND")
    window_target="$SESSION_NAME:$new_window_index"
  fi
fi

if [[ "$SYNC_PANES" == true && ${#ALL_PODS[@]} -gt 1 ]]; then
  tmux set-window-option -t "$window_target" synchronize-panes on
fi

if [[ -z "$CURRENT_SESSION" ]]; then
  tmux attach-session -t "$SESSION_NAME"
else
  tmux select-window -t "$window_target"
fi
