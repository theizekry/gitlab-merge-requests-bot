#!/bin/bash
# GitLab Merge Request Script
# Author: Islam Zekry
# GitHub: https://github.com/theizekry
# Description: This script automates the creation of Merge Requests on GitLab for one or more target branches in one hit.
# Version: 2.0
# Release Date: 07-2026
# Release note: Added URL-encoding for branch slashes and safe JSON payload encoding for commit messages.
# ----------------------------------------------------------------

# Some Colors for outputs.
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# Function to print & log errors
error() {
  local exit_on_error=${2:-true}  # Default: true (exit)
  echo
  echo -e "${RED}❗️ Error: $1${NC}"
  echo "$(date) - $1" >> "$HOME/gitlab_pr.log"
  
  if [[ "$exit_on_error" == "true" ]]; then
    exit 1
  fi
}

success() {
  local exit_after_echo=${2:-false}  # Default: false (continue)
  echo
  echo -e "${GREEN}$1${NC}"

  if [[ "$exit_after_echo" == "true" ]]; then
    exit 1
  fi
}

warning() {
  echo
  echo -e "${YELLOW}$1${NC}"
}

# Check if DEFAULT_TARGET_BRANCHES is set in the environment
if [[ -n "$DEFAULT_TARGET_BRANCHES" ]]; then
  IFS=' ' read -r -a DEFAULT_TARGET_BRANCHES <<< "$DEFAULT_TARGET_BRANCHES"
else
  DEFAULT_TARGET_BRANCHES=("master" "develop" "uat")
fi

# Function to display help message
show_help() {
  echo "Usage: $(basename "$0") [TARGET_BRANCHES...]"
  echo
  echo -e "${GREEN}Creates GitLab Merge Requests from the current branch to specified target branches.${NC}"
  echo
  echo "Prerequisites:"
  echo -e "${YELLOW} - A valid GitLab Personal Access Token with API & Write access${NC} For more details about access token visit https://shorturl.at/QEbyn."
  echo "  - Set the environment variables before running the script:"
  echo "    export GITLAB_TOKEN='your_token_here'"
  echo
  echo "Arguments:"
  echo "  TARGET_BRANCHES    (Optional) List of target branches for the Merge Request."
  echo "                     If not provided, the default branches will be used: ${DEFAULT_TARGET_BRANCHES[*]}"
  echo
  echo "Options:"
  echo "  -h, --help         Show this help message and exit."
  echo
  echo "Examples:"
  echo "  $(basename "$0")                 # Uses default target branches (master, develop, uat)"
  echo "  $(basename "$0") develop master  # Creates PRs only for 'develop' and 'master'"
  echo
  echo "About:"
  echo "  Author: Islam Zekry"
  echo "  GitHub: https://github.com/theizekry"
  echo "  Description: This script automates the creation of Merge Requests on GitLab for one or more target branches."
  echo "  Version: 2.0"
  echo "  Release Date: 07-2026"
  echo
  exit 0
}

# Check if help flag is passed
if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  show_help
fi

# Check Current version
if [[ "$1" == "-v" || "$1" == "--version" ]]; then
  success "GitPR Version 2.0" true
fi

# Check if the current directory is a Git repository
if ! git rev-parse --is-inside-work-tree &>/dev/null; then
  error "This script must be run inside a Git repository."
fi

# Get repository origin URL
REPO_URL=$(git config --get remote.origin.url)

# Ensure repository is a GitLab repository
if [[ ! "$REPO_URL" =~ gitlab.com ]]; then
  error "This script only supports GitLab repositories. Detected repository: $REPO_URL"
fi

# Configuration
GITLAB_URL="https://gitlab.com/api/v4"            
SOURCE_BRANCH=$(git branch --show-current)
PULL_REQUEST_DESCRIPTION=$(git log -1 --pretty=%B)

# Function to get the GitLab Project ID dynamically
fetch_project_id() {
  local repo_url repo_path response PROJECT_ID

  # 1. Get raw Git Remote URL
  repo_url=$(git config --get remote.origin.url)

  # 2. Strip out standard SSH, HTTPS, and trailing ".git" cleanly
  repo_path=$(echo "$repo_url" | sed -E 's#(https://gitlab.com/|git@gitlab.[a-z0-9.-]+:)##' | sed 's/\.git$//' | xargs)

  echo "🔍 Extracted Repository Path: $repo_path"

  # 3. URL-encode the slashes (convert / to %2F)
  local encoded_path=$(echo "$repo_path" | sed 's#/#%2F#g')

  echo "🌐 Hitting Endpoint: $GITLAB_URL/projects/$encoded_path"

  # 4. Make API call to get project details
  response=$(curl --silent --header "PRIVATE-TOKEN: $GITLAB_TOKEN" "$GITLAB_URL/projects/$encoded_path")

  # Extract Project ID using grep and sed
  PROJECT_ID=$(echo "$response" | grep -o '"id":[0-9]*' | sed 's/"id"://' | sed -n '1p')

  if [[ -z "$PROJECT_ID" ]]; then
    echo -e "${RED}GitLab API Debug Response: $response${NC}"
    error "Error: Could not fetch PROJECT_ID from GitLab. Ensure the path above matches your GitLab repository web URL."
  fi

  echo "✅ Project ID Found: $PROJECT_ID"
  export GITLAB_PROJECT_ID=$PROJECT_ID
}

# Function to verify GitLab Token
verify_gitlab_token() {
  local response
  response=$(curl --silent --header "PRIVATE-TOKEN: $GITLAB_TOKEN" "$GITLAB_URL/user")

  if ! echo "$response" | grep -q '"id":'; then
    error "Invalid GitLab Token! Please check and update your GITLAB_TOKEN."
    show_help
  fi
}

# Function to verify Project ID
verify_project_id() {
  local response
  response=$(curl --silent --header "PRIVATE-TOKEN: $GITLAB_TOKEN" "$GITLAB_URL/projects/$GITLAB_PROJECT_ID")

  if ! echo "$response" | grep -q '"id":'; then
    error "Invalid Project ID! Please check and update your GITLAB_PROJECT_ID."
    show_help
  fi
}

fetch_project_id

# Verify Token and Project ID if empty
if [[ -z "$GITLAB_TOKEN" ]]; then
  error "GitLab token is missing! Set it before running the script."
fi

if [[ -z "$GITLAB_PROJECT_ID" ]]; then
  error "Project ID is missing! Set it before running the script."
fi

# Verify AccessToken & Project ID
verify_gitlab_token
verify_project_id

# Check if the user provided target branches, otherwise use default ones
TARGET_BRANCHES=("$@")

if [[ ${#TARGET_BRANCHES[@]} -eq 0 ]]; then
  echo -e "\n${YELLOW}⚠️ No target branches specified. The default target branches will be used${NC}${GREEN}: ${DEFAULT_TARGET_BRANCHES[*]}${NC}"
  read -p "Do you want to proceed? (y/n): " confirm

  if [[ "$confirm" =~ ^[Yy]$ ]]; then
    TARGET_BRANCHES=("${DEFAULT_TARGET_BRANCHES[@]}")
    echo -e "${GREEN}✅ Proceeding with default branches: ${TARGET_BRANCHES[*]}${NC}\n"
  else
    error "Operation canceled by the user."
  fi
fi

# Check if branch exists locally
if [[ -z "$SOURCE_BRANCH" ]]; then
  echo -e "${RED} Error: You are not on a branch. Please checkout a branch first.${NC}"
  exit 1
fi

# Function to check if a branch exists in GitLab (handles slashes in branch names)
check_branch_exists() {
  local branch=$1
  local encoded_branch

  # Replace slashes with %2F for URL compatibility
  encoded_branch=$(echo "$branch" | sed 's#/#%2F#g')

  local response
  response=$(curl --silent --header "PRIVATE-TOKEN: $GITLAB_TOKEN" "$GITLAB_URL/projects/$GITLAB_PROJECT_ID/repository/branches/$encoded_branch")

  if echo "$response" | grep -q '"name":'; then
    return 0  # Branch exists
  else
    return 1  # Branch does not exist
  fi
}

# Prevent creating a Merge Request if the source branch is in the target branches
for TARGET_BRANCH in "${TARGET_BRANCHES[@]}"; do
  if [[ "$SOURCE_BRANCH" == "$TARGET_BRANCH" ]]; then
    error "-> Error: Source branch '$SOURCE_BRANCH' is one of the target branches ('$TARGET_BRANCH'). You cannot create a Merge Request from '$SOURCE_BRANCH' to itself."
    exit 1
  fi
done

# Function to get the URL of the opened Merge Request for the source and target branch
get_existing_mr_url() {
  local target_branch=$1

  curl --silent --get --header "PRIVATE-TOKEN: $GITLAB_TOKEN" \
    --data-urlencode "state=opened" \
    --data-urlencode "source_branch=$SOURCE_BRANCH" \
    --data-urlencode "target_branch=$target_branch" \
    "$GITLAB_URL/projects/$GITLAB_PROJECT_ID/merge_requests" \
    | python3 -c 'import json, sys; print(json.load(sys.stdin)[0]["web_url"])' 2>/dev/null
}

# Loop through each target branch and validate before creating a merge request
for TARGET_BRANCH in "${TARGET_BRANCHES[@]}"; do
  if check_branch_exists "$TARGET_BRANCH"; then

    TARGET_BRANCH_UC="$(echo "$TARGET_BRANCH" | awk '{print toupper(substr($0,1,1)) tolower(substr($0,2))}')"
    PULL_REQUEST_TITLE="$TARGET_BRANCH_UC | Merge $SOURCE_BRANCH → $TARGET_BRANCH"

    # Safely generate valid JSON payload using Python to handle all quotes and multiline commit messages
    PAYLOAD=$(python3 -c 'import json, sys; print(json.dumps({"source_branch": sys.argv[1], "target_branch": sys.argv[2], "title": sys.argv[3], "description": sys.argv[4]}))' "$SOURCE_BRANCH" "$TARGET_BRANCH" "$PULL_REQUEST_TITLE" "$PULL_REQUEST_DESCRIPTION")

    response=$(curl --silent --show-error --request POST "$GITLAB_URL/projects/$GITLAB_PROJECT_ID/merge_requests" \
      --header "PRIVATE-TOKEN: $GITLAB_TOKEN" \
      --header "Content-Type: application/json" \
      --data "$PAYLOAD")

    # Handle response
    if echo "$response" | grep -q '"id":'; then
      MERGE_REQUEST_URL=$(echo "$response" | grep -o '"web_url":"[^"]*' | sed -n '2p' | cut -d '"' -f 4)
      success "✅ Merge Request Created Successfully for [$TARGET_BRANCH_UC]"
      echo "  Click here to view: $MERGE_REQUEST_URL"
    elif echo "$response" | grep -qo "already exists"; then
      warning "❗️ Merge Request already exists for $SOURCE_BRANCH → $TARGET_BRANCH. Skipped..."
      EXISTING_MR_URL=$(get_existing_mr_url "$TARGET_BRANCH")
      if [[ -n "$EXISTING_MR_URL" ]]; then
        echo "  Click here to view: $EXISTING_MR_URL"
      else
        echo "  Could not fetch the existing Merge Request URL."
      fi
    else
      error "❗️ Failed to create Merge Request for $TARGET_BRANCH." false
    fi

  else
    error "❗️ Warning: Target branch '$TARGET_BRANCH' does not exist. Skipping..." false
  fi
done
