#!/bin/bash

####################################################################
# JeredMgr 1.1.9                                                  #
# A tool that helps you install, run, and update multiple projects #
# using Docker containers, systemd services, or custom scripts.    #
####################################################################

# Configuration
PROJECTS_DIR="./projects"           # projects directory, folder where all .env files live
SELFUPDATE_REPO_URL="https://github.com/JeredArc/jeredmgr.git"   # JeredMgr repository URL
GLOBAL_PAT_FILE="./global-pat.txt"  # file where the global GitHub PAT is stored
GLOBAL_CONFIG_FILE="./global-config.env"  # optional file for global settings (HOME_DIR, DATA_DIR, LOGS_DIR)
LOG_LINES=10                        # how many log lines to show with log by default when showing logs for all projects
DEFAULT_DOCKER_IMAGE="node:22-alpine3.20"
STATUS_CHECK_RETRIES=10             # how many times to retry checking status (100ms wait) after starting or stopping a project
VERSION=$(grep -E "^# JeredMgr [0-9]+\.[0-9]+\.[0-9]+" $0 | sed -E 's/^# JeredMgr ([0-9]+\.[0-9]+\.[0-9]+).*/\1/')
SCRIPT_NAME=$(basename "$0")

# Shell formatting
if [ -t 1 ]; then  # Only use colors when outputting to terminal
	ESC=$(echo -ne "\033")
	BOLD="${ESC}[1m"
	DIM="${ESC}[2m"
	ITALIC="${ESC}[3m"
	UNDERLINE="${ESC}[4m"
	RED="${ESC}[31m"
	GREEN="${ESC}[32m"
	YELLOW="${ESC}[33m"
	BLUE="${ESC}[34m"
	MAGENTA="${ESC}[35m"
	CYAN="${ESC}[36m"
	RESET="${ESC}[0m"
	DARKGRAY="${ESC}[90m"
	BRIGHTCYAN="${ESC}[96m"
	BRIGHTMAGENTA="${ESC}[95m"
else  # No colors when piping
	BOLD=""
	DIM=""
	ITALIC=""
	UNDERLINE=""
	RED=""
	GREEN=""
	YELLOW=""
	BLUE=""
	MAGENTA=""
	CYAN=""
	RESET=""
	DARKGRAY=""
	BRIGHTCYAN=""
	BRIGHTMAGENTA=""
fi

# Utility: Format section headers
format_header() {  # args: $text, reads: none, sets: none
	echo -e "${BOLD}${BLUE}${1//${RESET}/${RESET}${BOLD}${BLUE}}${RESET}"
}

# Utility: Format command names
format_command() {  # args: $command, reads: none, sets: none
	echo -e "${BOLD}${CYAN}${1//${RESET}/${RESET}${BOLD}${CYAN}}${RESET}"
}

# Utility: Format project names
format_project() {  # args: $project, reads: none, sets: none
	echo -e "${BOLD}${MAGENTA}${1//${RESET}/${RESET}${BOLD}${MAGENTA}}${RESET}"
}

# Utility: Format options and parameters
format_option() {  # args: $option, reads: none, sets: none
	echo -e "${BOLD}${ITALIC}${MAGENTA}${1//${RESET}/${RESET}${BOLD}${ITALIC}${MAGENTA}}${RESET}"
}

# Utility: Format variables
format_variable() {  # args: $variable_name, reads: none, sets: none
	echo -e "${BOLD}${DARKGRAY}${1//${RESET}/${RESET}${BOLD}${DARKGRAY}}${RESET}"
}

# Utility: Format paths
format_path() {  # args: $path, reads: $home_dir, sets: none
	local path="$1"
	if [ -n "$home_dir" ] && { [ "$path" = "$home_dir" ] || [[ "$path" == "$home_dir/"* ]]; }; then
		path="~${path#"$home_dir"}"  # Replace home directory with ~ (the same directory JeredMgr expands '~' to)
	fi
	echo -e "${UNDERLINE}${DARKGRAY}${path//${RESET}/${RESET}${UNDERLINE}${DARKGRAY}}${RESET}"
}

# Utility: Format success messages
format_success() {  # args: $message, reads: none, sets: none
	echo -e "${GREEN}Success:${RESET} $1"
}

# Utility: Format error messages
format_error() {  # args: $message, reads: none, sets: none
	echo -e "${RED}Error:${RESET} $1" 1>&2
}

# Utility: Format warning messages
format_warning() {  # args: $message, reads: none, sets: none
	echo -e "${YELLOW}Warning:${RESET} $1"
}

# Utility: Format status indicators
format_status() {  # args: $status, reads: none, sets: none
	case "$1" in
		"✓"|"Yes") echo -e "${GREEN}$1${RESET}" ;;
		"✗"|"No") echo -e "${RED}$1${RESET}" ;;
		"⏹") echo -e "${RED}$1${RESET}" ;;
		"?") echo -e "${YELLOW}$1${RESET}" ;;
		*) echo -e "${YELLOW}$1${RESET}" ;;
	esac
}

# Utility: List available commands and their descriptions.
list_commands() {  # args: none, reads: none, sets: none
	echo -e "Usage: ${BOLD}$SCRIPT_NAME${RESET} $(format_command "<command>") $(format_project "[project]") $(format_option "[options]")"
	echo -e ""
	format_header "# Available commands:"
	echo -e "   $(format_command "help")                Show help"
	echo -e "   $(format_command "add")                 Add a new (for now disabled) project (create its $(format_path ".env") file)"
	echo -e "   $(format_command "remove")              Remove project(s) (check for them being disabled, then delete their $(format_path ".env") file)"
	echo -e "   $(format_command "list")                List project(s) with status, path, and specified ${DARKGRAY}REF${RESET}"
	echo -e "   $(format_command "enable") $(format_project "[project]")    Install and enable project(s), run again to re-install"
	echo -e "   $(format_command "disable") $(format_project "[project]")   Disable and uninstall project(s)"
	echo -e "   $(format_command "start") $(format_project "[project]")     Start enabled project(s)"
	echo -e "   $(format_command "stop") $(format_project "[project]")      Stop project(s)"
	echo -e "   $(format_command "restart") $(format_project "[project]")   Restart enabled project(s)"
	echo -e "   $(format_command "status") $(format_project "[project]")    Show status (enabled + running) and extended status with explicit project name"
	echo -e "   $(format_command "logs") $(format_project "<project>")      Show logs for project(s)"
	echo -e "   $(format_command "path") $(format_project "<project>")      Get project's path (useful with ${BOLD}\`cd \$(jm path <project>)\`${RESET})"
	echo -e "   $(format_command "path:data") $(format_project "<project>") Get project's data directory (requires ${DARKGRAY}DATA_DIR${RESET} in $(format_path "global-config.env"))"
	echo -e "   $(format_command "path:logs") $(format_project "<project>") Get project's logs directory (requires ${DARKGRAY}LOGS_DIR${RESET} in $(format_path "global-config.env"))"
	echo -e "   $(format_command "config") $(format_project "<project>")    Get project's config ($(format_path ".env")) file path (useful with ${BOLD}\`less \$(jm config <project>)\`${RESET})"
	echo -e "   $(format_command "file") $(format_project "<project>")      Get project's $(format_path "docker-compose.yml") or $(format_path "<project-name>.service") file path (useful with ${BOLD}\`less \$(jm file <project>)\`${RESET})"
	echo -e "   $(format_command "shell") $(format_project "<project>")     Open a shell in the project container"
	echo -e "   $(format_command "dc") $(format_project "<project>") ${ITALIC}${DARKGRAY}<args>${RESET}  Run ${BOLD}\`docker compose\`${RESET} with arbitrary arguments in the project's context (all arguments after the project are passed unparsed)"
	echo -e "   $(format_command "update") $(format_project "[project]")    Update project(s) using git. With all projects, self-update is run at first. If you don't want that, use ${ITALIC}${DARKGRAY}'++'${RESET} as project name."
	echo -e "   $(format_command "checkout") $(format_project "<project>") ${ITALIC}${DARKGRAY}[ref]${RESET}  Set the project's ${DARKGRAY}REF${RESET} to a branch (followed on update) or a tag/commit (pinned, e.g. ${ITALIC}${DARKGRAY}'HEAD'${RESET} for the current one) and check it out, updating the project if enabled. With no ${ITALIC}${DARKGRAY}<ref>${RESET}, show the current ${DARKGRAY}REF${RESET} (branch, tag, or commit). ${ITALIC}${DARKGRAY}'-'${RESET} clears it and checks out the repository's default branch"
	echo -e "   $(format_command "self-update") | $(format_command "sup")   Update manager script"
	echo -e ""
	format_header "# Project specification:"
	echo -e "   - A project name can contain ${ITALIC}${DARKGRAY}'+'${RESET} as wildcard for matching projects"
	echo -e "   - Several projects can be given as one argument, separated by a comma without spaces (e.g. ${ITALIC}${DARKGRAY}'foo,bar'${RESET}). Each entry can be a name, a ${ITALIC}${DARKGRAY}'+'${RESET} wildcard, or ${ITALIC}${DARKGRAY}'.'${RESET}. An explicit list is used as given"
	echo -e "   - If no project name is provided (select all projects) or the wildcard matches multiple projects, a prompt will ask for confirmation"
	echo -e "   - If the special project name ${ITALIC}${DARKGRAY}'+'${RESET} is used, the command will be for all projects without confirmation"
	echo -e "   - If the special project name ${ITALIC}${DARKGRAY}'.'${RESET} is used, the current directory is walked up until a project's path, data, or logs directory matches, otherwise the command fails"
	echo -e ""
	format_header "# Options and parameters:"
	echo -e "   $(format_option "-q"), $(format_option "--quiet")                 Suppress prompts (for automation)"
	echo -e "   $(format_option "-f"), $(format_option "--force")                 Force actions without confirmation prompts (use with caution), check out a ${DARKGRAY}REF${RESET} despite local changes, reset to upstream if fast-forward fails on update"
	echo -e "   $(format_option "-s"), $(format_option "--no-status-check")       Don't retry checking status after starting or stopping a project"
	echo -e "   $(format_option "-r"), $(format_option "--no-restart")            Don't restart project(s) after updating"
	echo -e "   $(format_option "-n"), $(format_option "--number-of-lines") ${ITALIC}${DARKGRAY}<n>${RESET}   Show ${ITALIC}${DARKGRAY}n${RESET} log lines or use ${ITALIC}${DARKGRAY}'f'${RESET} (follow) for $(format_command "logs") command (default: follow for one project, $LOG_LINES lines when several are selected)"
}

# Command: Print detailed help and workflow information for JeredMgr.
show_help() {  # args: none, reads: none, sets: none
	echo -e "Welcome to JeredMgr ${BOLD}${GREEN}$VERSION${RESET}, a tool that helps you install, run, and update multiple projects"
	echo -e "using Docker containers, systemd services, or custom scripts!"
	echo -e ""
	list_commands
	echo -e ""
	format_header "# When installing (enabling or updating) a project, JeredMgr will:"
	echo -e ""
	echo -e "- Look for a $(format_path "setup.sh") script in the project path and run it."
	echo -e ""
	echo -e "- Type '${BOLD}docker${RESET}'"
	echo -e "   Link the $(format_path "<project-name>.docker-compose.yml") file in the projects directory, chosen in the following order:"
	echo -e "   - Already existing regular file $(format_path "<project-name>.docker-compose.yml") in the projects directory"
	echo -e "   - A $(format_path "docker-compose.yml") file in the project path"
	echo -e "   - A $(format_path "docker-compose-default.yml") file in the project path"
	echo -e "   - A valid $(format_path "<project-name>.docker-compose.yml") link file in the projects directory"
	echo -e "   - Look for a $(format_path "Dockerfile") in the project directory and create a $(format_path "<project-name>.docker-compose.yml") file in the projects directory from that"
	echo -e "     with a comment ${ITALIC}${DARKGRAY}'# Auto-generated by JeredMgr, will remove images on uninstall'${RESET}"
	echo -e "   - Otherwise offer to create a $(format_path "Dockerfile") in the project path"
	echo -e ""
	echo -e "- Type '${BOLD}service${RESET}'"
	echo -e "   Link the $(format_path "<project-name>.service") file in the projects directory, chosen in the following order:"
	echo -e "   - Already installed regular file $(format_path "<project-name>.service") in the projects directory"
	echo -e "   - A $(format_path "<project-name>.service") file in the project path"
	echo -e "   - A $(format_path "default.service") file in the project path"
	echo -e "   - A valid $(format_path "<project-name>.service") link file in the projects directory"
	echo -e "   - Otherwise offer to create a $(format_path "<project-name>.service") file in the projects directory"
	echo -e "   A link to the $(format_path "<project-name>.service") file will be created in $(format_path "/etc/systemd/system/")"
	echo -e ""
	format_header "# When running a project, JeredMgr will:"
	echo -e ""
	echo -e "- Type '${BOLD}docker${RESET}'"
	echo -e "  Run the project with ${BOLD}\`docker compose -f <project-name>.docker-compose.yml --project-directory <real-project-path> up -d\`${RESET} / ${BOLD}\`... down\`${RESET} etc."
	echo -e "  (The project path is passed with symlinks resolved, so relative paths in the compose file resolve from its actual location."
	echo -e "   For ${DARKGRAY}SUBDIR${RESET} projects, ${BOLD}\`-p <project-name>\`${RESET} is added unless the compose file sets a top-level ${DARKGRAY}name:${RESET}."
	echo -e "   Use ${BOLD}\`$SCRIPT_NAME dc <project> <args>\`${RESET} to run any docker compose command with the same parameters.)"
	echo -e "  (Keep in mind: If a docker project is stopped, it does not automatically start again on reboot,"
	echo -e "   as ${BOLD}\`docker compose ... down\`${RESET} removes the container. That way, changes to the compose file automatically take effect.)"
	echo -e ""
	echo -e "- Type '${BOLD}service${RESET}'"
	echo -e "  Run the project with ${BOLD}\`systemctl start <project-name>\`${RESET} / ${BOLD}\`... stop\`${RESET} etc."
	echo -e "  (Keep in mind: If a service project is stopped, it automatically starts again on reboot,"
	echo -e "   as ${BOLD}\`systemctl stop ...\`${RESET} does not disable the service. Changes to the service file will only take effect with calling enable again or on a reboot.)"
	echo -e ""
	echo -e "- Type '${BOLD}scripts${RESET}'"
	echo -e "  Look for the following scripts in the project path and run them with the corresponding commands:"
	echo -e "  - $(format_path "start.sh")"
	echo -e "  - $(format_path "stop.sh")"
	echo -e "  - $(format_path "restart.sh") (otherwise $(format_path "start.sh") + $(format_path "stop.sh"))"
	echo -e "  - $(format_path "status.sh")"
	echo -e "  - $(format_path "logs.sh")"
	echo -e ""
	format_header "# When uninstalling a project, JeredMgr will:"
	echo -e ""
	echo -e "- Stop the project if running"
	echo -e ""
	echo -e "- Type '${BOLD}docker${RESET}'"
	echo -e "   Remove the docker container"
	echo -e "   If the $(format_path "docker-compose.yml") file has the ${ITALIC}${DARKGRAY}'# Auto-generated ...'${RESET} comment, remove all docker images named <project-name>"
	echo -e ""
	echo -e "- Type '${BOLD}service${RESET}'"
	echo -e "   Delete the service file link from $(format_path "/etc/systemd/system/")"
	echo -e "   Remove the service with ${BOLD}\`systemctl daemon-reload\`${RESET}"
	echo -e ""
	echo -e "- Type '${BOLD}scripts${RESET}'"
	echo -e "  Look for a $(format_path "uninstall.sh") script in the project path and run it"
	echo -e ""
	echo -e "- The project with its $(format_path ".env") file isn't deleted, so it can be re-enabled again later"
	echo -e ""
	format_header "# When updating a project, JeredMgr will:"
	echo -e ""
	echo -e "- Look for an $(format_path "update.sh") script in the project path and run it"
	echo -e ""
	echo -e "- Else:"
	echo -e "  - Update the project using git if it's a git repository"
	echo -e "    (with ${DARKGRAY}SUBDIR${RESET}, install and restart only happen if the sub directory or one of the ${DARKGRAY}WATCH_PATHS${RESET} changed)"
	echo -e "    (with a ${DARKGRAY}REF${RESET} branch, that branch is checked out and followed, with a ${DARKGRAY}REF${RESET} tag or commit, it is checked out and not updated)"
	echo -e "  - Pull new images from the docker repositories if it's a docker project"
	echo -e ""
	format_header "# Further notes:"
	echo -e ""
	echo -e "- To select a sub directory from a git repository, provide it when creating the project or set the ${DARKGRAY}SUBDIR${RESET} variable in the $(format_path ".env") file"
	echo -e "  The full repo will then be cloned into $(format_path "<project-name>.fullgitrepo") in JeredMgr's projects directory,"
	echo -e "  and the project path will be set up as a link pointing to the sub directory."
	echo -e "  Additional paths inside the repo (e.g. shared config) can be set as space-separated ${DARKGRAY}WATCH_PATHS${RESET} in the $(format_path ".env") file."
	echo -e ""
	echo -e "- To use a different branch or pin a tag or commit, set the ${DARKGRAY}REF${RESET} variable in the $(format_path ".env") file or use the $(format_command "checkout") command"
	echo -e "  A remote branch name takes precedence over a tag or commit with the same name. Without ${DARKGRAY}REF${RESET}, the currently checked out branch is followed."
	echo -e "  $(format_command "checkout") without a ${ITALIC}${DARKGRAY}<ref>${RESET} shows the current one. Pass ${ITALIC}${DARKGRAY}'-'${RESET} to clear ${DARKGRAY}REF${RESET} and check out the repository's default branch."
	echo -e "  Switching is refused if the repository has local changes to tracked files, unless $(format_option "-f")/$(format_option "--force") is used (git then keeps non-conflicting changes)."
	echo -e ""
	echo -e "- Global settings can be stored in $(format_path "global-config.env") in JeredMgr's directory:"
	echo -e "  - ${DARKGRAY}HOME_DIR${RESET}: Directory used for '~' (default: the first parent of JeredMgr's directory that is a user's home directory)"
	echo -e "  - ${DARKGRAY}DATA_DIR${RESET} / ${DARKGRAY}LOGS_DIR${RESET}: Base directories for project data and logs (relative to JeredMgr's directory or starting with '~')"
	echo -e "    Each project gets ${DARKGRAY}JM_DATA_DIR${RESET} / ${DARKGRAY}JM_LOGS_DIR${RESET} (base directory + project name) exported to docker compose and scripts."
	echo -e "    (The old names ${DARKGRAY}JEREDMGR_DATA_DIR${RESET} / ${DARKGRAY}JEREDMGR_LOGS_DIR${RESET} are still exported as well.)"
}

################################################################################
# Utility functions
################################################################################

# Utility: check if git is installed, otherwise exit
ensure_git_installed() {  # args: none, reads: none, sets: none
	if ! command -v git >/dev/null 2>&1; then
		format_error "git is not installed or not in PATH."
		exit 1
	fi
}

# Utility: return whether git is available in supplied path
check_git_path() {  # args: $gitdir, reads: none, sets: none
	local gitdir="$1"
	if ! git -C "$gitdir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
		return 1
	fi
	return 0
}

# Utility: check whether upstream commit equals local commit without fetching (run in subshell, don't use format_ functions here!)
check_git_upstream() {  # args: $path, reads: none, sets: none
	local gitdir="$1"
	local upstream_ref
	upstream_ref=$(git -C "$gitdir" rev-parse --abbrev-ref --symbolic-full-name @{u} 2>/dev/null) || { echo "No upstream configured" 1>&2; return 1; }
	local remote_name=$(echo "$upstream_ref" | cut -d'/' -f1)
	local remote_branch=$(echo "$upstream_ref" | cut -d'/' -f2-)
	local upstream_commit
	upstream_commit=$(git -C "$gitdir" ls-remote --refs -q "$remote_name" "refs/heads/$remote_branch" 2>/dev/null) || {
		echo "Failed to get upstream commit" 1>&2
		return 1
	}
	upstream_commit=$(echo "$upstream_commit" | awk '{print $1}')
	if [ -z "$upstream_commit" ]; then
		echo "No upstream commit found" 1>&2
		return 1
	fi
	local local_commit=$(git -C "$gitdir" rev-parse HEAD 2>/dev/null)
	if [ "$upstream_commit" = "$local_commit" ]; then
		return 0
	else
		return 2
	fi
}	


# Utility: prompt user for global GitHub PAT and store it in $GLOBAL_PAT_FILE
prompt_global_pat() {  # args: none, reads: none, sets: pat
	if [ ! -f "$GLOBAL_PAT_FILE" ] || [ ! -s "$GLOBAL_PAT_FILE" ]; then
		if $option_quiet; then
			echo "Please run once without $(format_option "-q")/$(format_option "--quiet") to provide a global GitHub PAT." 1>&2
			return 1
		else
			read -p "Enter your global GitHub PAT: " pat
			touch "$GLOBAL_PAT_FILE"
			chmod 600 "$GLOBAL_PAT_FILE"
			echo "$pat" > "$GLOBAL_PAT_FILE"
		fi
	else
		# Check file permissions
		local file_perms=$(stat -c "%a" "$GLOBAL_PAT_FILE")
		if [ "$file_perms" != "600" ]; then
			if $option_quiet; then
				echo "Warning: Global PAT file has incorrect permissions ($file_perms instead of 600)!" 1>&2
			else
				if prompt_yes_no "Warning: Global PAT file has incorrect permissions ($file_perms instead of 600). Fix now?"; then
					chmod 600 "$GLOBAL_PAT_FILE"
				fi
			fi
		fi
	fi
	global_pat=$(<"$GLOBAL_PAT_FILE")
}

# Utility: get full repository URL including possible PAT from plain URL without PAT (run in subshell, don't use format_ functions here!)
get_repo_pat_url() {  # args: $repo_url $use_global_pat $local_pat, reads: $global_pat, sets: none
	local repo_url="$1"
	local use_global_pat="$2"
	local local_pat="$3"
	local pat=""

	if ! echo "$repo_url" | grep -q "github.com" && ($use_global_pat || [ -n "$local_pat" ]); then
		echo "Warning: PAT authentication is configured, but the repository is not a GitHub repository (doesn't contain 'github.com' in the URL)." 1>&2
		return 1
	fi

	if $use_global_pat; then
		if ! prompt_global_pat; then return 1; fi
		# Check if global_pat is empty
		if [ -z "$global_pat" ]; then
			echo "Please provide a global GitHub PAT or reconfigure the project to use a different authentication method!" 1>&2
			return 1
		fi
		pat="$global_pat"
	else
		pat="$local_pat"
	fi

	if [ -n "$pat" ]; then
		# GitHub expects token as password (x-access-token works for classic and fine-grained PATs)
		echo "${repo_url/github.com/x-access-token:${pat}@github.com}"
	else
		# No global PAT, local PAT is empty, assume either public repo or git-globally configured authentication
		echo "$repo_url"
	fi  
}

# Utility: set origin URL (with x-access-token PAT when configured, so git pull works outside JeredMgr too)
sync_git_origin_url() {  # args: [$origin_url], reads: $gitpath $repo_url $use_global_pat $local_pat, sets: none
	local origin_url="$1"
	if [ -z "$repo_url" ]; then return 0; fi
	git -C "$gitpath" remote get-url origin >/dev/null 2>&1 || return 0
	if [ -z "$origin_url" ]; then
		if ! origin_url=$(get_repo_pat_url "$repo_url" "$use_global_pat" "$local_pat"); then
			origin_url="$repo_url"
		fi
	fi
	git -C "$gitpath" remote set-url origin "$origin_url"
}

ref_is_branch=false
# Utility: check out the project's REF, a remote branch is switched to (and followed on update), a tag or commit is checked out detached (pinned)
checkout_git_ref() {  # args: none, reads: $gitpath $ref $option_force, sets: $ref_is_branch
	ref_is_branch=false
	if [ -z "$ref" ]; then return 0; fi
	# Fetch (including all tags) only if REF is unknown locally
	if ! git -C "$gitpath" rev-parse --verify --quiet "refs/remotes/origin/$ref" >/dev/null && ! git -C "$gitpath" rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
		echo "Fetching to find $(format_variable "REF") '$ref' ..."
		git -C "$gitpath" fetch --quiet --tags || { format_error "Failed to fetch from remote."; return 1; }
	fi
	local target_hash
	if git -C "$gitpath" rev-parse --verify --quiet "refs/remotes/origin/$ref" >/dev/null; then
		ref_is_branch=true
		if [ "$(git -C "$gitpath" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "$ref" ]; then return 0; fi
	elif target_hash=$(git -C "$gitpath" rev-parse --verify --quiet "$ref^{commit}"); then
		if [ "$(git -C "$gitpath" rev-parse HEAD 2>/dev/null)" = "$target_hash" ]; then return 0; fi
	else
		format_error "$(format_variable "REF") '$ref' is neither a remote branch nor a tag or commit in $(format_path "$gitpath")."
		return 1
	fi
	if [ -n "$(git -C "$gitpath" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
		if ! $option_force; then
			format_error "Repository $(format_path "$gitpath") has local changes, cannot check out '$ref'. Use $(format_option "-f")/$(format_option "--force") to check out anyway (git keeps non-conflicting changes)."
			return 1
		fi
		format_warning "Repository $(format_path "$gitpath") has local changes, checking out '$ref' anyway because $(format_option "-f")/$(format_option "--force") was used."
	fi
	if $ref_is_branch; then
		echo "Switching to branch '$ref' ..."
		git -C "$gitpath" switch --quiet "$ref" || { format_error "Failed to switch to branch '$ref'."; return 1; }
	else
		echo "Checking out pinned '$ref' ($(git -C "$gitpath" rev-parse --short "$target_hash")) ..."
		git -C "$gitpath" switch --quiet --detach "$target_hash" || { format_error "Failed to check out '$ref'."; return 1; }
	fi
}


# Utility: read value from .env file (run in subshell, don't use format_ functions here!)
read_env_value() {  # args: $key, reads: env_file, sets: none
	local key="$1"
	grep "^${key}=" "$env_file" | cut -d'#' -f1 | cut -d'=' -f2
}

# Utility: expand a leading '~' to the home directory determined at startup (run in subshell, don't use format_ functions here!)
expand_tilde() {  # args: $value, reads: $home_dir, sets: none
	local value="$1"
	if [ "$value" = "~" ] || [[ "$value" == "~/"* ]]; then
		if [ -z "$home_dir" ]; then
			echo "Cannot expand '~' in '$value': JeredMgr is not located inside a home directory, please set HOME_DIR in $GLOBAL_CONFIG_FILE." 1>&2
			return 1
		fi
		value="$home_dir${value:1}"
	fi
	echo "$value"
}

# Utility: create the project's data and logs directories, if configured
ensure_project_dirs() {  # args: none, reads: $JM_DATA_DIR $JM_LOGS_DIR, sets: none
	if [ -n "$JM_DATA_DIR" ]; then
		mkdir -p "$JM_DATA_DIR" || { format_error "Failed to create data directory $(format_path "$JM_DATA_DIR")."; return 1; }
	fi
	if [ -n "$JM_LOGS_DIR" ]; then
		mkdir -p "$JM_LOGS_DIR" || { format_error "Failed to create logs directory $(format_path "$JM_LOGS_DIR")."; return 1; }
	fi
}

# Utility: write or update a value in .env file
write_env_value() {  # args: $key $value, reads: $env_file, sets: none
	local key="$1"
	local value="$2"
	# Rewrite through a temporary file: macOS sed -i needs a backup suffix, GNU sed -i does not
	if grep -q "^${key}=" "$env_file"; then
		local env_tmp
		env_tmp=$(mktemp) || { format_error "Failed to update $(format_variable "$key") in $(format_path "$env_file")."; return 1; }
		sed "s|^${key}=.*|${key}=${value}|" "$env_file" > "$env_tmp" && mv "$env_tmp" "$env_file" || { rm -f "$env_tmp"; format_error "Failed to update $(format_variable "$key") in $(format_path "$env_file")."; return 1; }
	else
		echo "${key}=${value}" >> "$env_file" || { format_error "Failed to update $(format_variable "$key") in $(format_path "$env_file")."; return 1; }
	fi
	chmod 600 "$env_file"
}

# Utility: check project type
check_project_type() {  # args: none, reads: $type, sets: $type_checked
	# Check if type is one of the supported values
	type_checked=false  # certain to be boolean
	if [ "$type" = "docker" ] || [ "$type" = "service" ] || [ "$type" = "scripts" ]; then
		type_checked=true
	fi	
}

# Utility: load project values
load_project_values() {  # args: $project_name, reads: $home_dir $data_dir $logs_dir, sets: $project_name $env_file $enabled $repo_url $ref $subdir $watch_paths $path $gitpath $use_global_pat $local_pat $type $type_checked $JM_DATA_DIR $JM_LOGS_DIR $JEREDMGR_DATA_DIR $JEREDMGR_LOGS_DIR
	project_name="$1"
	env_file="$PROJECTS_DIR/$project_name.env"
	if [ ! -f "$env_file" ]; then
		format_error "Project $(format_project "$project_name") not found."
		exit 1
	fi

	enabled=$(read_env_value "ENABLED")
	if ! $enabled; then  # force to boolean
		enabled=false
	fi
	repo_url=$(read_env_value "REPO_URL")
	ref=$(read_env_value "REF")
	subdir=$(read_env_value "SUBDIR")
	watch_paths=$(read_env_value "WATCH_PATHS")
	local watch_path watch_paths_array
	read -ra watch_paths_array <<< "$watch_paths"  # split without glob expansion
	for watch_path in "${watch_paths_array[@]}"; do
		if [[ "$watch_path" == /* ]] || [[ "/$watch_path/" == */../* ]]; then
			format_error "Invalid WATCH_PATHS entry '$watch_path' for project $(format_project "$project_name"), it must be relative to the repository root and stay inside it."
			return 1
		fi
	done
	use_global_pat=$(read_env_value "USE_GLOBAL_PAT")
	if ! $use_global_pat; then  # force to boolean
		use_global_pat=false
	fi
	local_pat=$(read_env_value "LOCAL_PAT")
	path=$(read_env_value "PATH")
	path=$(expand_tilde "$path") || return 1
	type=$(read_env_value "TYPE")

	# Per-project data and logs directories, exported for docker compose and scripts (JEREDMGR_* are the old names, kept for existing compose files and scripts)
	if [ -n "$data_dir" ]; then
		export JM_DATA_DIR="$data_dir/$project_name"
		export JEREDMGR_DATA_DIR="$JM_DATA_DIR"
	else
		unset JM_DATA_DIR JEREDMGR_DATA_DIR
	fi
	if [ -n "$logs_dir" ]; then
		export JM_LOGS_DIR="$logs_dir/$project_name"
		export JEREDMGR_LOGS_DIR="$JM_LOGS_DIR"
	else
		unset JM_LOGS_DIR JEREDMGR_LOGS_DIR
	fi

	# Initialize gitpath based on whether subdir is specified
	if [ -n "$subdir" ]; then
		gitpath="$PROJECTS_DIR/${project_name}.fullgitrepo"
		# Migrate full git repo directory from pre-1.1.0 naming (<project-name>-fullgitrepo), messages to stderr to keep stdout clean for `path` command
		local old_gitpath="$PROJECTS_DIR/${project_name}-fullgitrepo"
		if [ ! -e "$gitpath" ] && [ -d "$old_gitpath" ]; then
			echo "Migrating full git repository $(format_path "$old_gitpath") to $(format_path "$gitpath") ..." 1>&2
			mv "$old_gitpath" "$gitpath" || { format_error "Failed to move full git repository."; return 1; }
			if [ -L "$path" ]; then
				ln -sfn "$gitpath/$subdir" "$path" || { format_error "Failed to re-link $(format_path "$path") to $(format_path "$gitpath/$subdir")."; return 1; }
			fi
		fi
	else
		gitpath="$path"
	fi

	check_project_type

	# Check if docker is installed
	if [ "$type" = "docker" ]; then
		if ! command -v docker >/dev/null 2>&1; then
			format_error "docker is not installed or not in PATH (needed for docker type project $(format_project "$project_name"))."
			return 1
		fi
	fi
}

# Utility: generate compose file content (run in subshell, don't use format_ functions here!)
generate_compose_file_content() {  # args: none, reads: $project_name $path, sets: none
	local dockerfile_contents=$(cat "$path/Dockerfile" 2>/dev/null)

	echo -e "# Auto-generated by JeredMgr, will remove images on uninstall"
	echo -e "services:"
	echo -e "  $project_name:"
	echo -e "    build: $path"
	echo -e "    container_name: $project_name"

	local ports=$(echo "$dockerfile_contents" | grep -E "^EXPOSE" | sed 's/EXPOSE //g' | sed 's/ /:/g' | sed 's/^/      - /g')
	if [ -n "$ports" ]; then
		echo -e "    ports:"
		echo -e "$ports"
	else
		echo -e "#    ports:"
		echo -e "#      - 8700:8700"
	fi

	local envvars=$(echo "$dockerfile_contents" | grep -E "^ENV" | sed 's/ENV //g' | sed 's/ /=/g' | sed 's/^/      - /g')
	if [ -n "$envvars" ]; then
		echo -e "    environment:"
		echo -e "$envvars"
	else
		echo -e "#    environment:"
		echo -e "#      - NODE_ENV=production"
	fi

	echo -e "    restart: always"
}

# Utility: Ensure a canonical symlinked compose file exists for the project, generating or linking as needed.
select_compose_file() {  # args: none, reads: $project_name $path $subdir, sets: $compose_file $compose_project_dir $compose_name_args
	compose_file="$PROJECTS_DIR/$project_name.docker-compose.yml"
	compose_project_dir=$(readlink -f "$path")  # real path, so relative paths in the compose file resolve from its actual location (e.g. inside a SUBDIR repo)
	# If already a regular file itself (not a symlink), use it
	if [ -f "$compose_file" ] && [ ! -L "$compose_file" ]; then
		echo -e "Using compose file: $(format_path "$compose_file")"
	fi
	# Otherwise, try to find the best compose file to link to
	if [ -f "$path/docker-compose.yml" ]; then
		echo -e "Linking compose file: $(format_path "$path/docker-compose.yml")"
		ln -sf "$path/docker-compose.yml" "$compose_file"
	elif [ -f "$path/docker-compose-default.yml" ]; then
		echo -e "Linking compose file: $(format_path "$path/docker-compose-default.yml")"
		ln -sf "$path/docker-compose-default.yml" "$compose_file"
	elif [ -f "$compose_file" ]; then
		# Already exists as a link file
		echo -e "Keeping linked compose file: $(format_path "$(readlink -f "$compose_file")")"
	elif [ -f "$path/Dockerfile" ]; then
		# Generate a compose file in projects dir
		echo -e "┌── GENERATING FILE: $(format_path "$compose_file") ───"
		local compose_content=$(generate_compose_file_content)
		echo -e "$compose_content" > "$compose_file"  # write to file
		echo -e "$compose_content" | sed 's/^/│ /'
		echo -e "└─────────────────────────$(printf '─%.0s' $(seq 1 ${#compose_file}))"
		echo -e "Using generated compose file: $(format_path "$compose_file")"
	else
		if ! $option_quiet && prompt_yes_no "No compose file or Dockerfile found. Generate a Dockerfile in $path?"; then
			local dockerfile="$path/Dockerfile"
			echo -e "┌── GENERATING FILE: $(format_path "$dockerfile") ───"
			local dockerfile_fullcontent=""
			dockerfile_content+="FROM $DEFAULT_DOCKER_IMAGE\n"
			dockerfile_content+="WORKDIR /usr/src/app\n"
			dockerfile_content+="RUN corepack enable\n"
			dockerfile_content+="COPY . .\n"
			suggested_entrypoint="node index.js"
			if [ -f "$path/yarn.lock" ] || grep -q -s "packageManager: 'yarn" "$path/package.json"; then
				suggested_entrypoint="yarn start"
				dockerfile_content+="RUN yarn set version stable\n"
				dockerfile_content+="RUN yarn install\n"
			elif [ -f "$path/package.json" ]; then
				suggested_entrypoint="npm start"
				dockerfile_content+="RUN npm install\n"
			fi
			dockerfile_fullcontent+="$dockerfile_content"
			echo -e "$dockerfile_content" | sed 's/^/│ /'
			dockerfile_content=""
			read -p "> Entrypoint (e.g. $suggested_entrypoint): " entrypoint
			dockerfile_content+="ENTRYPOINT [\"${entrypoint// /\", \"}\"]\n"
			read -p "> Port (e.g. 8700 or 8700:8700 or leave blank to use default): " port
			if [ -n "$port" ]; then
				dockerfile_content+="EXPOSE $port\n"
			fi
			local envvar=""
			while true; do
				read -p "> New environment variable (type as 'KEY=value', leave blank to finish): " envvar
				if [ -z "$envvar" ]; then
					break
				fi
				dockerfile_content+="ENV $envvar\n"
			done
			if [ -z "$envvar" ]; then
				dockerfile_content+="# ENV NODE_ENV=production\n"
			fi
			dockerfile_fullcontent+="$dockerfile_content"
			echo -e "$dockerfile_content"
			echo -e "└─────────────────────────$(printf '─%.0s' $(seq 1 ${#dockerfile}))"
			if prompt_yes_no "Do you want to edit the Dockerfile?"; then  # ask first, so user can Ctrl-C out
				echo -e "$dockerfile_fullcontent" > "$dockerfile"  # write to file
				${EDITOR:-vi} "$dockerfile"
			else
				echo -e "$dockerfile_fullcontent" > "$dockerfile"  # write to file
			fi
			# Now generate compose file
			echo -e "┌── GENERATING FILE: $(format_path "$compose_file") ───"
			local compose_content=$(generate_compose_file_content)
			echo -e "$compose_content" | sed 's/^/│ /'
			echo -e "└─────────────────────────$(printf '─%.0s' $(seq 1 ${#compose_file}))"
			if prompt_yes_no "Do you want to edit the docker compose file?"; then  # ask first, so user can Ctrl-C out
				echo -e "$compose_content" > "$compose_file"  # write to file
				${EDITOR:-vi} "$compose_file"
			else
				echo -e "$compose_content" > "$compose_file"  # write to file
			fi
			echo -e "Using generated compose file: $(format_path "$compose_file")"
		else
			$option_quiet && echo "To generate a Dockerfile, run this command without $(format_option "-q")/$(format_option "--quiet")."
			compose_file=""
			return 1
		fi
	fi
	set_compose_name_args
}

# Utility: check if the compose file (link or file) exists for the project
check_compose_file() {  # args: none, reads: $project_name $path $subdir, sets: $compose_file $compose_project_dir $compose_name_args
	compose_file="$PROJECTS_DIR/$project_name.docker-compose.yml"
	compose_project_dir=$(readlink -f "$path")  # real path, so relative paths in the compose file resolve from its actual location (e.g. inside a SUBDIR repo)
	set_compose_name_args
	if [ ! -f "$compose_file" ]; then
		return 1
	fi
}

# Utility: for SUBDIR projects, use the unique project name as compose project name instead of the sub directory's name, unless the compose file sets a top-level name
set_compose_name_args() {  # args: none, reads: $compose_file $project_name $subdir, sets: $compose_name_args
	compose_name_args=()
	if [ -n "$subdir" ] && ! grep -q '^name:' "$compose_file" 2>/dev/null; then
		compose_name_args=(-p "$project_name")
	fi
}

# Utility: Ensure a canonical symlinked service file exists for the project, generating or linking as needed.
select_service_file() {  # args: none, reads: $project_name $path, sets: $service_file
	service_file="$PROJECTS_DIR/$project_name.service"
	# If already a regular file itself (not a symlink), use it
	if [ -f "$service_file" ] && [ ! -L "$service_file" ]; then
		echo "Using service file: $service_file"
	fi
	# Otherwise, try to find the best service file to link to
	if [ -f "$path/$project_name.service" ]; then
		echo "Linking service file: $path/$project_name.service"
		ln -sf "$path/$project_name.service" "$service_file"
	elif [ -f "$path/default.service" ]; then
		echo "Linking service file: $path/default.service"
		ln -sf "$path/default.service" "$service_file"
	elif [ -f "$service_file" ]; then
		# Already exists as a link file
		echo "Keeping linked service file: $(readlink -f "$service_file")"
	else
		if ! $option_quiet && prompt_yes_no "No service file found. Generate one?"; then
			local servicefile="$PROJECTS_DIR/$project_name.service"
			echo "┌── GENERATING FILE: $servicefile ───"
			local service_content=""
			service_content+="# Auto-generated by JeredMgr\n"
			service_content+="[Unit]\n"
			service_content+="Description=$project_name (managed by JeredMgr)\n"
			service_content+="After=network.target\n"
			service_content+="\n"
			service_content+="[Service]\n"
			service_content+="Type=simple\n"
			service_content+="User=$USER\n"
			service_content+="WorkingDirectory=$path\n"
			echo -e "$service_content" > "$servicefile"  # write to file
			echo -e "$service_content" | sed 's/^/│ /'
			service_content=""
			local startcmd
			read -p "> Start command (absolute or relative to $path): " startcmd
			service_content+="ExecStart=$startcmd\n"
			service_content+="Restart=always\n"
			while true; do
				read -p "> New environment variable (type as 'KEY=value', leave blank to finish): " service_envvar
				if [ -z "$service_envvar" ]; then
					break
				fi
				service_content+="Environment=\"$service_envvar\"\n"
			done
			service_content+="\n"
			service_content+="[Install]\n"
			service_content+="WantedBy=multi-user.target\n"
			echo -e "$service_content" >> "$servicefile"  # append to file
			echo -e "$service_content" | sed 's/^/│ /'
			echo "└─── $servicefile ───────────────────"
			if prompt_yes_no "Do you want to edit the service file?"; then
				${EDITOR:-vi} "$servicefile"
			fi
			echo "Linking service file: $servicefile"
			ln -sf "$servicefile" "$service_file"
		else
			$option_quiet && echo "To generate a service file, run this command without $(format_option "-q")/$(format_option "--quiet")."
			service_file=""
			return 1
		fi
	fi
}

# Utility: check if the service file (link or file) exists for the project and the systemd service link points to it
check_service_file() {  # args: none, reads: $project_name, sets: $service_file
	service_file="$PROJECTS_DIR/$project_name.service"
	service_link="/etc/systemd/system/$project_name.service"
	if [ ! -f "$service_file" ] || [ "$(readlink "$service_link")" != "$service_file" ]; then
		return 1
	fi
}


# Utility: Prompt the user for a yes/no answer and return 0 for yes, 1 for no.
prompt_yes_no() {  # args: $prompt, reads: none, sets: none
	local prompt="$1"
	while true; do
		local yn
		read -n 1 -p "$(echo -e "${ITALIC}${prompt}${RESET} (${BOLD}y${RESET}/${BOLD}n${RESET}): ")" yn
		case $yn in
			[Yy]*)
				echo ""
				return 0
				;;
			[Nn]*)
				echo ""
				return 1
				;;
			*)
				echo -e " - ${RED}Please answer ${BOLD}y${RESET}${RED} or ${BOLD}n${RESET}${RED}.${RESET}"
				;;
		esac
	done
}

# Utility: Check if a file is executable
check_executable() {  # args: $file, reads: none, sets: none
	local file="$1"
	if [ ! -x "$file" ]; then
		if ! $option_quiet && prompt_yes_no "File '$file' is not executable. Make it executable?"; then
			chmod +x "$file"
		else
			return 1
		fi
	fi
}

lasttitle=""
# Utility: Start a pass-through progress indicator
startprogress() {   # args: $title, reads: none, sets: $lasttitle
	lasttitle=$1
	echo "$lasttitle"
}
lastoutput=""
# Utility: Pass-through the current line of output from a command
showprogress() {   # args: $command $args..., reads: none, sets: $lastoutput
	lastoutput=""
	local prevlen=0

	local fifo=$(mktemp -u)
	mkfifo "$fifo"
	"$@" &> "$fifo" &  # in background
	local cmd_pid=$!

	while IFS= read -r line; do
		curlen=${#line}
		[[ $curlen -lt $prevlen ]] && printf "\r%-${prevlen}s"
		printf "\r$line"
		prevlen=$curlen
		lastoutput+="$line"$'\n'
	done < "$fifo"

	wait "$cmd_pid"
	local retval=$?

	printf "\r%-${prevlen}s\r"
	return $retval
}
# Utility: End a pass-through progress indicator
endprogress() {   # args: $statustext, reads: none, sets: $lasttitle
	printf "\e[A"  # cursor up
	if [ -n "$lasttitle" ]; then
		echo "$lasttitle" "$1"
	else
		echo "$1"
	fi
	lasttitle=""
}

# Utility: Run script
run_script() {  # args: $script, reads: $path, sets: none
	local script="$1"
	if ! check_executable "$path/$script"; then
		echo "Script '$path/$script' is not executable, skipping."
	else
		echo "Running $path/$script"
		"$path/$script" || { retval=$?; echo "Script $script failed with exit code $retval" 1>&2; return $retval; }
	fi
}


################################################################################
# Commands
################################################################################

# Command: Add a new project by prompting the user and creating a .env file.
command_add() {  # args: $project_name, reads: none, sets: $project_name $env_file $owner $repo $ref $use_global_pat $local_pat $path $type $repo_url $repo_pat_url
	local project_name="$1"

	if $option_quiet; then
		format_error "Command $(format_command "add") cannot be called with $(format_option "-q")/$(format_option "--quiet")."
		return 1
	fi

	if [ -z "$project_name" ]; then
		read -p "Project name: " project_name
	fi
	# Validate project name format
	if ! [[ "$project_name" =~ ^[a-z][a-z_0-9-]*$ ]]; then  # also a valid docker compose project name
		format_error "Project name must start with a lowercase letter and contain only lowercase letters, numbers, underscores, and dashes."
		return 1
	fi
	env_file="${PROJECTS_DIR}/${project_name}.env"
	if [ -f "$env_file" ]; then
		format_error "Project already exists."
		return 1
	fi

	read -p "GitHub owner: " owner
	if [ -z "$owner" ]; then
		echo "Project will not have a GitHub repository."
		repo=""
		ref=""
		subdir=""
		watch_paths=""
		local_pat=""
		use_global_pat=false
		repo_url=""
	else
		read -p "GitHub repository name (default: $project_name): " repo
		if [ -z "$repo" ]; then
			repo=$project_name
		fi
		read -p "Branch to follow or tag/commit to pin (default: remote default branch): " ref
		read -p "Subdirectory inside git repo (default: none): " subdir
		watch_paths=""
		if [ -n "$subdir" ]; then
			read -p "Additional paths inside git repo whose changes require a restart, space-separated (default: none): " watch_paths
		fi
		read -p "Use global GitHub PAT? (y/n, default: n): " use_global_pat
		[[ $use_global_pat == [Yy]* ]] && use_global_pat=true || use_global_pat=false
		local_pat=""
		if ! $use_global_pat; then
			read -p "Project-specific GitHub PAT (leave blank to use no PAT): " local_pat
		fi
		repo_url="https://github.com/${owner}/${repo}.git"
	fi
	local default_path="$original_dir"
	if ! [[ "$original_dir" == *"/$project_name" ]]; then default_path+="/$project_name"; fi
	read -p "Project path (default: $default_path): " path
	if [ -z "$path" ]; then
		path="$default_path"
	fi
	type_checked=false
	type=""
	while ! $type_checked; do
		read -p "$([ -n "$type" ] && echo "Invalid type '$type', try again" || echo "Project type") (docker/service/scripts): " type
		check_project_type
	done

	{
		echo "ENABLED=false"
		echo "REPO_URL=$repo_url"
		[ -n "$ref" ] && echo "REF=$ref"
		[ -n "$subdir" ] && echo "SUBDIR=$subdir"
		[ -n "$watch_paths" ] && echo "WATCH_PATHS=$watch_paths"
		echo "USE_GLOBAL_PAT=$use_global_pat"
		echo "LOCAL_PAT=$local_pat"
		echo "PATH=$path"
		echo "TYPE=$type"
	} > "$env_file"

	format_success "Successfully added project $(format_project "$project_name")."
	echo -e "You can now enable and install it with \`${BOLD}$SCRIPT_NAME enable $project_name${RESET}\`."
}

# Command: Remove a project by deleting the .env file.
command_remove() {  # args: $project_name, reads: $env_file $project_name $enabled $gitpath $subdir $path, sets: $env_file
	load_project_values "$1" || return 1
	if $enabled; then
		format_error "Project $(format_project "$project_name") is enabled, please disable it first."
		return 1
	fi
	if ! $option_force && ! prompt_yes_no "Are you sure you want to remove project $(format_project "$project_name")?"; then
		echo "Cancelled."
		return
	fi
	rm -f "$env_file"
	rm -f "$PROJECTS_DIR/$project_name.docker-compose.yml"
	rm -f "$PROJECTS_DIR/$project_name.docker-compose.yml.bak"
	rm -f "$PROJECTS_DIR/$project_name.docker-compose.yml.bak2"
	rm -f "$PROJECTS_DIR/$project_name.service"

	# If using subdir, ask about removing the full git repo
	if [ -n "$subdir" ] && [ -d "$gitpath" ]; then
		if ! $option_quiet && prompt_yes_no "Do you want to remove the full git repository at $(format_path "$gitpath")?"; then
			rm -rf "$gitpath"
			# If project path is a symlink, remove it and create empty dir
			if [ -L "$path" ]; then
				rm -f "$path"
				mkdir -p "$path"
				echo -e "Removed symlink at $(format_path "$path") and created empty directory"
			fi
			echo -e "Removed git repository at $(format_path "$gitpath")"
		else
			echo -e "Git repository at $(format_path "$gitpath") kept for potential reuse."
		fi
	fi

	format_success "Successfully removed project $(format_project "$project_name")."
}

# Command: List a single project with its enabled status, path, and specified REF.
command_list() {  # args: $project_name, reads: $enabled $project_name $path $ref, sets: none
	load_project_values "$1" || return 1
	local statusicon
	if $enabled; then
		local running_status=$(get_running_status)
		if [ "$running_status" = "Yes" ]; then
			statusicon="✓"
		elif [ "$running_status" = "No" ]; then
			statusicon="⏹"
		else
			statusicon="?"
		fi
	else
		statusicon="✗"
	fi
	echo -e "$(format_status "$statusicon") $(format_project "$project_name"): $(format_path "$path")$([ -n "$ref" ] && echo " ($(format_path "$ref"))")"
}

# Utility: Run setup.sh if present and perform type-specific install/setup logic for the project.
run_install() {  # args: none, reads: $repo_url $ref $use_global_pat $local_pat $path $type $project_name $gitpath $subdir, sets: none
	# check if type is supported
	if ! $type_checked; then
		format_warning "Unknown or unsupported type '$type', skipping install."
		return 1
	fi

	if [ -z "$repo_url" ]; then
		echo "Project has no git repository, skipping clone."
	else
		if [ -n "$subdir" ]; then  # Subdir mode: full repo is inside projects dir
			# Check if we need to move an existing git repo
			if [ ! -d "$gitpath" ] && [ -d "$path" ] && check_git_path "$path"; then
				# If project is enabled, require disable first
				if $enabled; then
					format_error "Found existing git repository at $(format_path "$path"), cannot move to $(format_path "$gitpath") while project is enabled, please disable it first."
					return 1
				fi
				echo "Found existing git repository at $(format_path "$path"), moving to $(format_path "$gitpath") ..."
				mkdir -p "$(dirname "$gitpath")"
				mv "$path" "$gitpath" || { format_error "Failed to move git repository."; return 1; }
			fi
		fi

		# Create or verify gitpath (for both subdir and non-subdir mode)
		if [ ! -d "$gitpath" ] || [ -z "$(ls -A "$gitpath" 2>/dev/null)" ]; then
			repo_pat_url=$(get_repo_pat_url "$repo_url" "$use_global_pat" "$local_pat") || { echo "Could not get repository PAT URL." 1>&2; return 1; }
			echo "Cloning $repo_url $([ "$repo_url" != "$repo_pat_url" ] && echo "using PAT") into $(format_path "$gitpath") ..."
			mkdir -p "$(dirname "$gitpath")"
			git clone "$repo_pat_url" "$gitpath" || { format_error "Clone failed. Check credentials and repository access."; return 1; }
		elif ! check_git_path "$gitpath"; then
			format_error "Directory $(format_path "$gitpath") exists but is not a git repository."
			return 1
		fi
		sync_git_origin_url
		checkout_git_ref || return 1

		if [ -n "$subdir" ]; then  # Subdir mode: full repo is inside projects dir
			# Verify subdir exists in the repository
			if [ ! -d "$gitpath/$subdir" ]; then
				format_error "Specified subdirectory $(format_path "$subdir") not found in repository at $(format_path "$gitpath")."
				return 1
			fi

			# Create or update symlink
			if [ -L "$path" ]; then
				local current_target=$(readlink -f "$path")
				local expected_target=$(readlink -f "$gitpath/$subdir")
				if [ "$current_target" != "$expected_target" ]; then
					echo "Fixing symlink $(format_path "$path") to point to $(format_path "$gitpath/$subdir")"
					rm "$path"
					ln -sf "$gitpath/$subdir" "$path"
				fi
			else
				if [ -d "$path" ]; then
					format_error "Path $(format_path "$path") exists but is not a symlink, cannot link to specified repo subdir."
					return 1
				fi
				echo "Creating symlink from $(format_path "$path") to $(format_path "$gitpath/$subdir")"
				mkdir -p "$(dirname "$path")"
				ln -sf "$gitpath/$subdir" "$path"
			fi
		fi
	fi

	ensure_project_dirs || return 1

	did_run_setup=false
	# run setup.sh if exists for all project types
	if [ -f "$path/setup.sh" ]; then
		run_script "setup.sh" || return 1;
		did_run_setup=true
	fi

	# run type-specific install/setup logic
	case "$type" in
		docker)
			if ! select_compose_file; then
				format_error "No docker compose file could be determined."
				return 1
			fi
			echo "Building possible docker images ..."
			docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" build
			;;
		service)
			if ! select_service_file; then
				format_error "No service file could be determined."
				return 1
			fi

			service_link="/etc/systemd/system/$project_name.service"
			if [ -f "$service_link" ] && [ "$(readlink "$service_link")" != "$service_file" ]; then
				format_error "A service file already exists at $(format_path "$service_link"), cannot install $(format_project "$project_name")."
				return 1
			fi
			if [ ! -L "$service_link" ]; then
				ln -sf "$service_file" "$service_link" || { format_error "Failed to link service file $(format_path "$service_link") to $(format_path "$service_file")"; return 1; }
				echo "Linked service file $(format_path "$service_link") to $(format_path "$service_file")"
			else
				echo "Service file $(format_path "$service_link") already linked to $(format_path "$service_file")"
			fi

			echo "Reloading systemd daemon ..."
			systemctl daemon-reload
			;;
		scripts)
			if ! $did_run_setup; then
				format_warning "No $(format_path "setup.sh") script found in $(format_path "$path"), only setting ENABLED=true."
			fi
			;;
	esac
}

# Command: Enable a project by running install/setup and setting ENABLED=true in the .env file.
command_enable() {  # args: $project_name, reads: $env_file, sets: none
	load_project_values "$1" || return 1
	if ! run_install; then
		format_error "Install failed with project $(format_project "$project_name"), $($enabled && echo "disabling project" || echo "project remains disabled")"
		write_env_value "ENABLED" "false"
		return 1
	fi
	if $enabled; then
		format_success "Successfully re-installed project $(format_project "$project_name"), it was already enabled."
	else
		write_env_value "ENABLED" "true" || return 1
		format_success "Successfully installed and enabled project $(format_project "$project_name")."
	fi
	if $enabled && [ "$(get_running_status)" = "Yes" ]; then
		echo "Restarting project $(format_project "$project_name") now."
		command_restart "$project_name" || return 1
	else
		echo -e "You can now start it with \`${BOLD}$SCRIPT_NAME start $project_name${RESET}\`."
	fi
}

# Command: Disable and uninstall a project, performing type-specific cleanup and setting ENABLED=false.
command_disable() {  # args: $project_name, reads: $env_file $type $path, sets: none
	load_project_values "$1" || return 1
	if ! $enabled; then
		format_warning "Already disabled, skipping."
		return
	fi
	if ! $type_checked; then
		format_warning "Unknown or unsupported type '$type', skipping uninstall."
	else
		case "$type" in
			docker)
				if ! check_compose_file; then
					format_warning "No valid docker compose file found, possibly already uninstalled."
				else
					if grep -q '# Auto-generated by JeredMgr, will remove images on uninstall' "$compose_file"; then
						echo "Stopping possibly running docker containers and removing images ..."
						docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" down --rmi all
						if [ -f "$compose_file" ]; then
							# Check if compose file was auto-generated and matches current content
							if [ $(cat "$compose_file") = $(generate_compose_file_content) ]; then
								rm "$compose_file"
							else
								mv "$compose_file.bak" "$compose_file.bak2" 2>/dev/null
								mv "$compose_file" "$compose_file.bak"
								echo "Created backup of compose file to $(format_path "$compose_file.bak")."
							fi
						fi
					else
						echo "Stopping possibly running docker containers ..."
						docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" down
					fi
				fi
				;;
			service)
				if ! check_service_file; then
					if systemctl status "$project_name" > /dev/null 2>&1; then
						format_warning "Warning: No valid project service file found, but found systemd service $(format_project "$project_name")! There might be another service with the same name!"
					else
						format_warning "No valid service file and no systemd service found, possibly already uninstalled."
					fi
				else
					echo "Stopping systemd service $(format_project "$project_name") ..."
					systemctl stop "$project_name"
					rm -f "$service_link"
					echo -e "Removed service file link $(format_path "$service_link")."
				fi
				echo "Reloading systemd daemon ..."
				systemctl daemon-reload
				;;
			scripts)
				if [ -f "$path/uninstall.sh" ]; then
					run_script "uninstall.sh" || return 1;
				else
					format_warning "No uninstall.sh script found in $path, only setting ENABLED=false."
				fi
				;;
		esac
	fi
	write_env_value "ENABLED" "false" || return 1
	format_success "Successfully $($type_checked && echo "uninstalled and disabled" || echo "disabled") project $(format_project "$project_name")."
}

# Utility: Get the running status of a project: Yes, No, Unknown. (run in subshell, don't use format_ functions here!)
get_running_status() {  # args: none, reads: $type $path $project_name, sets: none
	case "$type" in
		docker)
			if ! check_compose_file; then
				echo "Unknown"
				return
			else
				running=$(docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" ps --services --filter status=running 2>/dev/null) || running=""
				[ -n "$running" ] && echo "Yes" || echo "No"
			fi
			;;
		service)
			if ! check_service_file; then
				echo "Unknown"
				return
			else
				active=$(systemctl is-active "$project_name" 2>/dev/null) || active=""
				[ "$active" = "active" ] && echo "Yes" || echo "No"
			fi
			;;
		scripts)
			echo "Unknown"
			;;
	esac
}


# Command: Start a project if enabled, using the appropriate method for its type.
command_start() {  # args: $project_name, reads: $enabled $type $path $project_name, sets: none
	load_project_values "$1" || return 1
	if ! $enabled; then
		format_warning "Not enabled, skipping start."
		return
	fi
	if ! $type_checked; then
		format_warning "Unknown or unsupported type '$type', skipping start."
		return 1
	fi
	local running_status=$(get_running_status)
	if [ "$running_status" = "Yes" ] && ! $option_force && ($option_quiet || ! prompt_yes_no "Project seems to be running. Trigger start anyway?"); then
		echo "Already running, skipping start."
		return
	fi
	ensure_project_dirs || return 1
	local check_status=false
	case "$type" in
		docker)
			if ! check_compose_file; then
				format_error "No valid docker compose file found, cannot start."
				return 1
			fi
			docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" up -d
			check_status=true
			;;
		service)
			if ! check_service_file; then
				format_error "No valid service file found, cannot start."
				return 1
			fi
			systemctl start "$project_name"
			check_status=true
			;;
		scripts)
			if [ -f "$path/start.sh" ]; then
				run_script "start.sh" || return 1;
			else
				format_error "No $(format_path "start.sh") script found in $(format_path "$path")."
				return 1
			fi
			;;
	esac

	if ! $check_status; then
		format_success "Project $(format_project "$project_name") started."
		return
	fi

	local i=0
	local max_retries=$STATUS_CHECK_RETRIES
	if $option_no_status_check; then
		max_retries=0
	fi
	while [ $i -le $max_retries ]; do
		[ $i -gt 0 ] && sleep 0.1
		running_status=$(get_running_status)
		if [ "$running_status" = "Yes" ]; then
			format_success "Successfully started project $(format_project "$project_name")."
			return
		fi
		((i++))
	done
	if [ "$running_status" = "No" ]; then
		format_error "Failed to start project $(format_project "$project_name"), still not running after $(((i - 1) * 100))ms timeout."
	else
		format_warning "Running status unknown for project $(format_project "$project_name")."
	fi
	return 1
}

# Command: Stop a project using the appropriate method for its type.
command_stop() {  # args: $project_name, reads: $type $path $project_name, sets: none
	load_project_values "$1" || return 1
	if ! $type_checked; then
		format_warning "Unknown or unsupported type '$type', skipping stop."
		return 1
	fi
	local running_status=$(get_running_status)
	if [ "$running_status" = "No" ] && ! $option_force && ($option_quiet || ! prompt_yes_no "Project seems to be stopped. Trigger stop anyway?"); then
		echo "Already stopped, skipping stop."
		return
	fi
	local check_status=false
	case "$type" in
		docker)
			if ! check_compose_file; then
				format_error "No valid docker compose file found, cannot stop."
				return 1
			fi
			docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" down
			check_status=true
			;;
		service)
			if ! check_service_file; then
				format_error "No valid service file found, cannot stop."
				return 1
			fi
			systemctl stop "$project_name"
			check_status=true
			;;
		scripts)
			if [ -f "$path/stop.sh" ]; then
				run_script "stop.sh" || return 1;
			else
				format_error "No $(format_path "stop.sh") script found in $(format_path "$path")."
				return 1
			fi
			;;
	esac

	if ! $check_status; then
		format_success "Project $(format_project "$project_name") stopped."
		return
	fi

	local i=0
	local max_retries=$STATUS_CHECK_RETRIES
	if $option_no_status_check; then
		max_retries=0
	fi
	while [ $i -le $max_retries ]; do
		[ $i -gt 0 ] && sleep 0.1
		running_status=$(get_running_status)
		if [ "$running_status" = "No" ]; then
			format_success "Successfully stopped project $(format_project "$project_name")."
			return
		fi
		i=$((i + 1))
	done
	if [ "$running_status" = "Yes" ]; then
		format_error "Failed to stop project $(format_project "$project_name"), still running after $(((i - 1) * 100))ms timeout."
	else
		format_warning "Running status unknown for project $(format_project "$project_name")."
	fi
	return 1
}

# Command: Restart a project if enabled, using the appropriate method for its type.
command_restart() {  # args: $project_name, reads: $enabled $type $path $project_name, sets: none
	load_project_values "$1" || return 1
	if ! $enabled; then
		format_warning "Not enabled, skipping restart."
		return
	fi
	if ! $type_checked; then
		format_warning "Unknown or unsupported type '$type', skipping restart."
		return 1
	fi
	ensure_project_dirs || return 1
	case "$type" in
		docker)
			if ! check_compose_file; then
				format_error "No valid docker compose file found, cannot restart."
				return 1
			fi
			docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" down
			docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" up -d
			;;
		service)
			if ! check_service_file; then
				format_error "No valid service file found, cannot restart."
				return 1
			fi
			systemctl restart "$project_name"
			;;
		scripts)
			if [ -f "$path/restart.sh" ]; then
				run_script "restart.sh" || return 1;
			elif [ -f "$path/stop.sh" ] && [ -f "$path/start.sh" ]; then
				run_script "stop.sh" || return 1;
				run_script "start.sh" || return 1;
			else
				format_error "No $(format_path "restart.sh") or $(format_path "start.sh") + $(format_path "stop.sh") scripts found in $(format_path "$path")."
				return 1
			fi
			;;
	esac
	format_success "Successfully restarted project $(format_project "$project_name")."
}

# Command: Show the status of a project, including enabled/running state and git status.
command_status() {  # args: $project_name, reads: $enabled $type $path $project_name $repo_url $ref $use_global_pat $local_pat $all_projects $gitpath, sets: none
	load_project_values "$1" || return 1
	echo -e "Enabled: $(format_status "$($enabled && echo "✓" || echo "✗")")"
	if ! $type_checked; then
		format_warning "Unknown or unsupported type '$type', skipping status."
		return 1
	fi
	case "$type" in
		docker)
			running_status=$(get_running_status)
			echo -e "Running: $(format_status "$running_status")"
			if ! check_compose_file; then
				echo -e "Docker compose file: ${RED}Not found${RESET}"
			else
				echo -e "Docker compose file: $(format_path "$compose_file")$([ -L "$compose_file" ] && echo " (→ $(format_path "$(readlink -f "$compose_file")"))")"
			fi
			;;
		service)
			running_status=$(get_running_status)
			echo -e "Running: $(format_status "$running_status")"
			if ! check_service_file; then
				echo -e "Service file: ${RED}Not found${RESET}"
			else
				echo -e "Service file: $(format_path "$service_file")$([ -L "$service_file" ] && echo " (→ $(format_path "$(readlink -f "$service_file")"))")"
			fi
			;;
		scripts)
			if [ -f "$path/status.sh" ]; then
				run_script "status.sh" || return 1;
			else
				format_warning "No $(format_path "status.sh") script found in $(format_path "$path")."
			fi
			;;
	esac
	echo -e "Project path: $(format_path "$path")"
	echo -e "Repository: $(format_path "$repo_url")"
	if [ -n "$ref" ]; then
		echo -e "Ref: $(format_path "$ref")"
	fi
	if [ -n "$subdir" ]; then
		echo -e "Subdirectory: $(format_path "$subdir")"
	fi
	if [ -n "$watch_paths" ]; then
		echo -e "Watch paths: $(format_path "$watch_paths")"
	fi
	if [ -n "$JM_DATA_DIR" ]; then
		echo -e "Data directory: $(format_path "$JM_DATA_DIR")"
	fi
	if [ -n "$JM_LOGS_DIR" ]; then
		echo -e "Logs directory: $(format_path "$JM_LOGS_DIR")"
	fi
	if $use_global_pat; then
		echo "Authentication: Using global PAT"
	elif [ -n "$local_pat" ]; then
		echo "Authentication: Using project-specific PAT"
	else
		echo "Authentication: Public repository or globally configured"
	fi
	# Check for git updates
	echo -n "Git status: "
	if check_git_path "$gitpath"; then
		if [ -n "$ref" ] && ! git -C "$gitpath" rev-parse --verify --quiet "refs/remotes/origin/$ref" >/dev/null; then  # pinned to a tag or commit
			if [ "$(git -C "$gitpath" rev-parse HEAD 2>/dev/null)" = "$(git -C "$gitpath" rev-parse --verify --quiet "$ref^{commit}")" ]; then
				echo -e "${GREEN}Pinned to '$ref'${RESET} ($(git -C "$gitpath" rev-parse --short HEAD))"
			else
				format_warning "Pinned $(format_variable "REF") '$ref' is not checked out, run $(format_command "update") or $(format_command "enable")"
			fi
		elif [ -n "$ref" ] && [ "$(git -C "$gitpath" rev-parse --abbrev-ref HEAD 2>/dev/null)" != "$ref" ]; then
			format_warning "Branch $(format_variable "REF") '$ref' is not checked out, run $(format_command "update") or $(format_command "enable")"
		else
			local error_msg
			error_msg=$(check_git_upstream "$gitpath" 2>&1)
			if [ $? -eq 0 ]; then
				echo -e "${GREEN}Up to date!${RESET}$([ $type = "docker" ] && echo " (There might be new docker images available though)")"
			else
				format_warning "${error_msg:-Update available}"
			fi
		fi
	else
		format_warning "Git repository not set up!"
	fi

	if ! $all_projects && ( [ "$type" = "docker" ] || [ "$type" = "service" ] ); then
		echo ""
		case "$type" in
			docker)
				docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" ps -a
				;;
			service)
				systemctl status "$project_name" --no-pager -n 0
				;;
		esac
	fi
}

# Command: Show logs for a project using the appropriate method for its type.
command_logs() {  # args: $project_name, reads: $type $path $project_name $multiple_projects $parameter_lines, sets: none
	load_project_values "$1" || return 1
	if ! $type_checked; then
		format_warning "Unknown or unsupported type '$type', skipping logs."
		return 1
	fi
	case "$type" in
		docker)
			if ! check_compose_file; then
				format_warning "No valid docker compose file found, cannot show logs."
				return 1
			fi
			docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" logs $(! $multiple_projects && [ "$parameter_lines" = "f" ] && echo "-f" || echo "-n ${parameter_lines//f/$LOG_LINES}")
			;;
		service)
			if ! check_service_file; then
				format_warning "No valid service file found, cannot show logs."
				return 1
			fi
			journalctl -u "$project_name" $(! $multiple_projects && [ "$parameter_lines" = "f" ] && echo "-f" || echo "-n ${parameter_lines//f/$LOG_LINES}")
			;;
		scripts)
			if [ -f "$path/logs.sh" ]; then
				run_script "logs.sh" || return 1;
			else
				format_warning "No $(format_path "logs.sh") script found in $(format_path "$path")."
				return 1
			fi
			;;
	esac
}

# Command: Output the project's path, or its data or logs directory
command_path() {  # args: $project_name [$kind], reads: $path $subdir $JM_DATA_DIR $JM_LOGS_DIR, sets: none
	local kind="$2"  # "data", "logs", or empty for the project path
	load_project_values "$1" || return 1
	if [ "$kind" = "data" ]; then
		if [ -z "$JM_DATA_DIR" ]; then
			format_error "DATA_DIR is not set in $(format_path "$GLOBAL_CONFIG_FILE")."
			return 1
		fi
		echo "$JM_DATA_DIR"
	elif [ "$kind" = "logs" ]; then
		if [ -z "$JM_LOGS_DIR" ]; then
			format_error "LOGS_DIR is not set in $(format_path "$GLOBAL_CONFIG_FILE")."
			return 1
		fi
		echo "$JM_LOGS_DIR"
	elif [ -n "$subdir" ] && [ -L "$path" ]; then
		readlink -f "$path"  # real path inside the full git repo, so relative paths behave like in jeredmgr's docker compose calls
	else
		echo "$path"
	fi
}

# Command: Output the project's config file path
command_config() {  # args: $project_name, reads: $env_file, sets: none
	load_project_values "$1" || return 1
	echo "$env_file"
}

# Command: Output the project's docker-compose/service file path
command_file() {  # args: $project_name, reads: $compose_file $service_file, sets: none
	load_project_values "$1" || return 1
	if ! $type_checked; then
		format_error "Unknown or unsupported type '$type'."
		return 1
	fi
	case "$type" in
		docker)
			if ! check_compose_file; then
				format_error "No valid docker compose file found for project $(format_project "$project_name"), cannot get file path."
				return 1
			fi
			echo "$compose_file"
			;;
		service)
			if ! check_service_file; then
				format_error "No valid service file found for project $(format_project "$project_name"), cannot get file path."
				return 1
			fi
			echo "$service_file"
			;;
		scripts)
			if [ -f "$path/docker-compose.yml" ]; then
				echo "$path/docker-compose.yml"
			elif [ -f "$path/service.sh" ]; then
				echo "$path/service.sh"
			else
				format_error "'scripts' type project $(format_project "$project_name") seems to have neither $(format_path "docker-compose.yml") nor $(format_path "service.sh") file."
				return 1
			fi
			;;
	esac

}

# Command: Open a shell in the project container (docker only).
command_shell() {  # args: $project_name, reads: $enabled $type $path $project_name, sets: none
	load_project_values "$1" || return 1
	if [ "$type" != "docker" ]; then
		format_error "Shell command is only available for docker projects."
		return 1
	fi
	if ! $enabled; then
		format_error "Project is not enabled, cannot open shell."
		return 1
	fi
	if ! check_compose_file; then
		format_error "No valid docker compose file found, cannot open shell."
		return 1
	fi

	# Check if container is running
	local running_status=$(get_running_status)
	if [ "$running_status" != "Yes" ]; then
		format_error "Container is not running, cannot open shell."
		return 1
	fi

	# Get all service names from docker-compose.yml
	local services=$(docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" ps --services)
	if [ -z "$services" ]; then
		format_error "Could not determine service names from docker compose file."
		return 1
	fi

	# Count number of services
	local service_count=$(echo "$services" | wc -l)
	
	if [ "$service_count" -eq 1 ]; then
		# If only one service, use it directly
		local service_name="$services"
	else
		# If multiple services, allow user to select by prefix
		if $option_quiet; then
			echo "Multiple services found, using first one (run without $(format_option "-q")/$(format_option "--quiet") next time to choose):"
			echo "$services"
			service_name=$(echo "$services" | head -n1)
		else
			echo "Multiple services found:"
			echo "$services"
			read -p "Enter (start of) service name: " prefix

			# First check for exact match
			local exact_match=$(echo "$services" | grep -x "$prefix")
			if [ -n "$exact_match" ]; then
				service_name="$prefix"
			else
				# If no exact match, look for prefix matches
				local matches=$(echo "$services" | grep "^$prefix")
				local match_count=$(echo "$matches" | wc -l)
				
				if [ -z "$matches" ]; then
					format_error "No services match '$prefix*'!"
					return 1
				elif [ "$match_count" -eq 1 ]; then
					service_name="$matches"
				else
					format_error "Provided service name is ambiguous!"
					return 1
				fi
			fi
		fi
	fi

	format_header "Opening container-shell for project $(format_project "$project_name") service ${DARKGRAY}$service_name${RESET}:"
	docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" exec "$service_name" sh -l
}

# Command: Run docker compose with arbitrary arguments in the project's context (docker only).
command_dc() {  # args: $project_name, reads: $type $dc_args, sets: none
	load_project_values "$1" || return 1
	if [ "$type" != "docker" ]; then
		format_error "Command $(format_command "dc") is only available for docker projects."
		return 1
	fi
	if ! check_compose_file; then
		format_error "No valid docker compose file found, is the project enabled?"
		return 1
	fi
	ensure_project_dirs || return 1
	docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" "${dc_args[@]}"
}

is_manager_updating=false
did_git_update=false
# Command: Update the git repository for a project.
update_git_repo() {  # args: none, reads: $gitpath $repo_url $ref $use_global_pat $local_pat $subdir $watch_paths $is_manager_updating $option_force, sets: $did_git_update
	did_git_update=false
	if ! check_git_path "$gitpath"; then
		format_warning "Path is not a git repository, skipping git repository update."
		return
	fi
	repo_pat_url=$(get_repo_pat_url "$repo_url" "$use_global_pat" "$local_pat") || { format_error "Could not get repository PAT URL."; return 1; }
	sync_git_origin_url "$repo_pat_url"
	echo "Fetching updates ..."
	local previous_hash=$(git -C "$gitpath" rev-parse --short HEAD 2>/dev/null)
	git -C "$gitpath" fetch --quiet || { echo "Failed to fetch upstream" 1>&2; return 1; }
	checkout_git_ref || return 1
	if [ -n "$ref" ] && ! $ref_is_branch; then
		format_success "Pinned to '$ref', skipping git repository update."
	else
		local local_branch=$(git -C "$gitpath" rev-parse --abbrev-ref HEAD 2>/dev/null)
		local upstream_ref
		upstream_ref=$(git -C "$gitpath" rev-parse --abbrev-ref --symbolic-full-name @{u} 2>/dev/null) || { echo "No upstream configured" 1>&2; return 1; }
		local behind
		behind=$(git -C "$gitpath" rev-list --count "$local_branch..$upstream_ref" 2>/dev/null) || {
			format_error "Failed to get commit count"
			return 1
		}
		if ! [[ "$behind" =~ ^[0-9]+$ ]]; then
			format_error "Invalid commit count returned by git ($behind)"
			return 1
		fi
		if [ "$behind" -eq 0 ]; then
			format_success "$($is_manager_updating && echo "JeredMgr" || echo "Git repository") is already up to date$($is_manager_updating && echo " ($VERSION)")!"
		else
			echo "Updating $($is_manager_updating && echo "JeredMgr from $VERSION" || echo "git repository") ($behind commits behind) ..."
			startprogress ""
			if showprogress git -C "$gitpath" merge --ff-only "$upstream_ref"; then
				if $is_manager_updating; then
					endprogress "$(format_success "Self-update complete from $previous_hash to $(git -C "$gitpath" rev-parse --short HEAD 2>/dev/null)")"
				else
					endprogress "$(format_success "Successfully updated git repository from $previous_hash to $(git -C "$gitpath" rev-parse --short HEAD 2>/dev/null)")"
				fi
			else
				endprogress "$(format_error "Update failed with exit code $?!")"
				echo "$lastoutput"
				if $is_manager_updating || ! $option_force; then
					$is_manager_updating || echo -e "Use $(format_option "-f")/$(format_option "--force") to reset to $upstream_ref (discarding local commits and changes to tracked files)."
					return 1
				fi
				format_warning "Resetting to $upstream_ref because $(format_option "-f")/$(format_option "--force") was used, discarding local commits and changes to tracked files!"
				git -C "$gitpath" reset --quiet --hard "$upstream_ref" || { format_error "Reset failed."; return 1; }
				format_success "Successfully reset git repository from $previous_hash to $(git -C "$gitpath" rev-parse --short HEAD 2>/dev/null)"
			fi
		fi
	fi
	local current_hash=$(git -C "$gitpath" rev-parse --short HEAD 2>/dev/null)
	if [ "$current_hash" != "$previous_hash" ]; then
		did_git_update=true
		# For SUBDIR projects, only changes in the subdirectory or in the watch paths require install and restart
		if ! $is_manager_updating && [ -n "$subdir" ]; then
			local watch_paths_array
			read -ra watch_paths_array <<< "$watch_paths"  # split without glob expansion
			if git -C "$gitpath" diff --quiet "$previous_hash" "$current_hash" -- "$subdir" "${watch_paths_array[@]}"; then
				echo -e "No changes in subdirectory $(format_path "$subdir")$([ -n "$watch_paths" ] && echo " or watch paths $(format_path "$watch_paths")")."
				did_git_update=false
			fi
		fi
	fi
}

dangling_docker_images=""
dangling_docker_hashes=""
did_docker_update=false
# Utility: Update docker images if the project is a docker project.
update_docker_images() {
	did_docker_update=false
	if [ $type = "docker" ] && check_compose_file; then
		# pull images separately to track whether something was updated instead of `docker compose pull`
		local config_output
		config_output=$(docker compose -f "$compose_file" --project-directory "$compose_project_dir" "${compose_name_args[@]}" config 2>/dev/null) || {
			format_error "Failed to get docker compose config"
			return 1
		}
		# skip images of services with a build section: they only exist locally and are rebuilt by run_install
		local images=$(echo "$config_output" | awk '
			function flush() { if (image != "" && !build) print image; image = ""; build = 0 }
			/^[^ \t]/ { flush(); in_services = ($0 ~ /^services:/); next }
			in_services && /^  [^ \t]/ { flush(); next }
			in_services && /^    build:/ { build = 1 }
			in_services && /^    image: / { image = $2 }
			END { flush() }
		')
		if [ -z "$images" ]; then
			echo "No pullable images found in docker compose file (services with a build section are rebuilt on install)."
		else
			echo "Checking for new docker images:"
			local updated=0
			local new_dangling=""
			local new_dangling_hashes=""
			while IFS= read -r image; do
				[ -n "$image" ] || continue
				startprogress "  - ${image}:"
				showprogress docker image pull "$image" || {
					endprogress "$(format_error "Update failed with exit code $?!")"
					echo "$lastoutput"
					return 1
				}
				if echo "$lastoutput" | grep -q "Status: Image is up to date"; then
					endprogress "${GREEN}Already up to date${RESET}"
				else
					endprogress "${GREEN}Updated successfully${RESET}"
					((updated++))
				fi
				# Get dangling images for this image name
				local dangling_info=$(docker images --format "  - {{.Repository}}:{{.Tag}} {{.ID}}" --filter "dangling=true" --filter "reference=${image%:*}")
				local dangling_hash=$(docker images --format "{{.ID}}" --filter "dangling=true" --filter "reference=${image%:*}")
				if [ -n "$dangling_info" ]; then
					[ -n "$new_dangling" ] && new_dangling+=$'\n'
					new_dangling+="$dangling_info"
					[ -n "$new_dangling_hashes" ] && new_dangling_hashes+=" "
					new_dangling_hashes+="$dangling_hash"
				fi
			done <<< "$images"
			if [ -n "$new_dangling_hashes" ]; then
				echo "Obsolete (dangling) images will be listed at the end of the update(s)."
				[ -n "$dangling_docker_images" ] && dangling_docker_images+=$'\n'
				dangling_docker_images+="Project $(format_project "$project_name"):"$'\n'"$new_dangling"
				[ -n "$dangling_docker_hashes" ] && dangling_docker_hashes+=" "
				dangling_docker_hashes+="$new_dangling_hashes"
			fi
			if [ $updated -ne 0 ]; then
				format_success "Successfully updated $updated docker image(s)."
				did_docker_update=true
			else
				format_success "All docker images already up to date."
			fi
		fi
	fi
}

# Command: Update a project by pulling from git, running install/setup, and restarting if successful.
command_update() {  # args: $project_name, reads: $path $repo_url $use_global_pat $local_pat $project_name, sets: none
	load_project_values "$1" || return 1

	if [ -f "$path/update.sh" ]; then
		run_script "update.sh" || return 1;
	else
		update_git_repo || return 1
		update_docker_images || return 1
		if ! $did_git_update && ! $did_docker_update; then
			echo "No relevant updates were made, skipping install and restart."
			return
		fi
	fi

	if ! run_install; then
		format_error "Post-update install failed. Skipping restart."
		return 1
	fi

	echo ""
	format_success "Update complete."
	if $option_no_restart; then
		echo "Skipping restart because $(format_option "-r")/$(format_option "--no-restart") was used."
		return 0
	fi
	if [ "$(get_running_status)" = "Yes" ]; then
		echo "Restarting project after update ..."
		command_restart "$project_name" || return 1
	else
		echo "Project is not running, skipping restart."
	fi
}

# Command: Set the project's REF (branch to follow, or tag/commit to pin) and check it out, updating (installing and restarting) the project if enabled. With no ref, show the current one. '-' clears REF.
command_checkout() {  # args: $project_name, reads: $checkout_ref $env_file $enabled $gitpath $repo_url $use_global_pat $local_pat $ref $project_name, sets: $ref
	load_project_values "$1" || return 1
	if [ -z "$checkout_ref" ]; then
		# Show the configured REF and whether it is a branch, tag, or commit. With none set, show the checkout instead.
		if [ -n "$ref" ]; then
			local ref_kind
			if ! check_git_path "$gitpath"; then
				ref_kind="repository not cloned yet"
			elif [ "$ref" = "HEAD" ]; then  # origin/HEAD exists, but checkout treats HEAD as the current commit
				ref_kind="commit"
			elif git -C "$gitpath" rev-parse --verify --quiet "refs/remotes/origin/$ref" >/dev/null; then
				ref_kind="branch"
			elif git -C "$gitpath" rev-parse --verify --quiet "refs/tags/$ref" >/dev/null; then
				ref_kind="tag"
			elif git -C "$gitpath" rev-parse --verify --quiet "refs/heads/$ref" >/dev/null; then
				ref_kind="branch"
			elif git -C "$gitpath" rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
				ref_kind="commit"
			else
				ref_kind="not a branch, tag, or commit in this repository"
			fi
			echo -e "$(format_variable "REF")=$(format_path "$ref") ($ref_kind)"
		elif check_git_path "$gitpath"; then
			local head_name head_tag head_short
			head_name=$(git -C "$gitpath" rev-parse --abbrev-ref HEAD 2>/dev/null)
			head_short=$(git -C "$gitpath" rev-parse --short HEAD 2>/dev/null)
			if [ "$head_name" != "HEAD" ]; then
				echo -e "No $(format_variable "REF") is set. Currently checked out: branch $(format_path "$head_name")"
			elif head_tag=$(git -C "$gitpath" describe --exact-match --tags HEAD 2>/dev/null); then
				echo -e "No $(format_variable "REF") is set. Currently checked out: tag $(format_path "$head_tag") ($(format_path "$head_short"))"
			else
				echo -e "No $(format_variable "REF") is set. Currently checked out: commit $(format_path "$head_short")"
			fi
		else
			echo -e "No $(format_variable "REF") is set."
		fi
		echo -e "Use \`${BOLD}$SCRIPT_NAME checkout $project_name -${RESET}\` to reset $(format_variable "REF") and check out the repository's default branch. Without $(format_variable "REF"), the checked out branch is followed."
		return
	fi
	if [ "$checkout_ref" = "-" ]; then
		if ! grep -q "^REF=" "$env_file"; then
			echo -e "No $(format_variable "REF") is set."
			return
		fi
		# Switch to the remote's default branch before clearing REF, so a failed checkout leaves the pin in place
		if check_git_path "$gitpath"; then
			if [ -n "$repo_url" ]; then
				repo_pat_url=$(get_repo_pat_url "$repo_url" "$use_global_pat" "$local_pat") || { format_error "Could not get repository PAT URL."; return 1; }
				sync_git_origin_url "$repo_pat_url"
			fi
			echo "Determining the repository's default branch ..."
			local default_ref default_branch
			local queried_remote=false
			if git -C "$gitpath" remote set-head origin --auto >/dev/null 2>&1; then
				queried_remote=true
			fi
			default_ref=$(git -C "$gitpath" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null) || default_ref=""
			default_branch="${default_ref#origin/}"
			if [ -z "$default_branch" ]; then
				format_error "Could not determine the repository's default branch, $(format_variable "REF") was not reset."
				return 1
			fi
			if ! $queried_remote; then
				format_warning "Could not query the remote, using the previously recorded default branch '$default_branch'."
			fi
			ref="$default_branch"
			checkout_git_ref || { format_error "$(format_variable "REF") was not reset."; return 1; }
		fi
		local env_tmp
		env_tmp=$(mktemp) || { format_error "Failed to reset $(format_variable "REF")."; return 1; }
		grep -v "^REF=" "$env_file" > "$env_tmp" && mv "$env_tmp" "$env_file" || { rm -f "$env_tmp"; format_error "Failed to reset $(format_variable "REF")."; return 1; }
		chmod 600 "$env_file"
		ref=""
		if check_git_path "$gitpath"; then
			format_success "Reset $(format_variable "REF") and checked out the default branch '$default_branch'."
			if $enabled; then
				command_update "$project_name" || { format_error "$(format_variable "REF") was reset, but updating failed. Fix the problem and run $(format_command "update") again."; return 1; }
			else
				echo -e "Project is disabled, enable it with \`${BOLD}$SCRIPT_NAME enable $project_name${RESET}\`."
			fi
		else
			format_success "Reset $(format_variable "REF") in $(format_path "$env_file")."
			echo "The repository's default branch will be checked out when it is cloned."
		fi
		return
	fi
	if ! check_git_path "$gitpath"; then
		if [ -z "$repo_url" ]; then
			format_error "Project $(format_project "$project_name") has no git repository."
			return 1
		fi
		write_env_value "REF" "$checkout_ref" || return 1
		format_success "Set $(format_variable "REF")=$checkout_ref, it will be checked out when the repository is cloned on $(format_command "enable")."
		return
	fi
	repo_pat_url=$(get_repo_pat_url "$repo_url" "$use_global_pat" "$local_pat") || { format_error "Could not get repository PAT URL."; return 1; }
	sync_git_origin_url "$repo_pat_url"
	echo "Fetching updates ..."
	git -C "$gitpath" fetch --quiet --tags || { format_error "Failed to fetch from remote."; return 1; }
	# Keep remote branch and tag names, store anything else (e.g. HEAD or a short hash) as full commit hash
	ref="$checkout_ref"
	if [ "$ref" = "HEAD" ] || { ! git -C "$gitpath" rev-parse --verify --quiet "refs/remotes/origin/$ref" >/dev/null && ! git -C "$gitpath" rev-parse --verify --quiet "refs/tags/$ref" >/dev/null; }; then  # origin/HEAD exists, but isn't a branch
		ref=$(git -C "$gitpath" rev-parse --verify --quiet "$checkout_ref^{commit}") || {
			format_error "'$checkout_ref' is neither a remote branch nor a tag or commit in $(format_path "$gitpath")."
			return 1
		}
	fi
	write_env_value "REF" "$ref" || return 1
	echo -e "Set $(format_variable "REF")=$ref in $(format_path "$env_file")."
	if $enabled; then
		command_update "$project_name" || { format_error "$(format_variable "REF") is set, but updating failed, fix the problem and run $(format_command "update") again."; return 1; }
	else
		checkout_git_ref || { format_error "$(format_variable "REF") is set, but checking out failed, fix the problem and run $(format_command "checkout") or $(format_command "enable") again."; return 1; }
		format_success "Checked out '$ref', project is disabled, enable it with \`${BOLD}$SCRIPT_NAME enable $project_name${RESET}\`."
	fi
}

# Command: Update the manager script itself from the remote repository.
command_selfupdate() {  # args: none, reads: none, sets: none
	if $option_internal_recursive; then
		format_success "Successfully updated JeredMgr to $VERSION."
		return
	fi
	gitpath=$(dirname "$0")
	repo_url="$SELFUPDATE_REPO_URL"
	ref=""
	use_global_pat=false
	local_pat=""
	is_manager_updating=true
	update_git_repo || { format_error "Failed to update JeredMgr."; return 1; }
	is_manager_updating=false

	if $did_git_update; then
		chmod +x "$0"
		echo "Restarting JeredMgr ..."
		"$0" "${original_args[@]}" --internal-recursive
		exit $?
	fi
}

################################################################################    
# MAIN
################################################################################

# Utility: loop through projects
for_each_project() {  # args: $action, reads: $project_name $projects_list $multiple_projects, sets: none
	local action="$1"
	local all_success=true

	local action_upper=$(echo "$action" | tr '[:lower:]' '[:upper:]')
	if ! $multiple_projects; then
		format_header "###   ${action_upper} single project:  $(format_project "$project_name")   ###"
		command_${action} "$project_name" || all_success=false
	else
		if [ "$action" = "list" ]; then
			format_header "###   LIST $($all_projects && echo "all" || echo "selected") $(echo "$projects_list" | wc -l) projects   ###"
		fi
		local is_first=true
		while IFS= read -r project_name; do
			if [ "$action" != "list" ]; then
				if ! $is_first; then
					echo -e "${DIM}----------------------------------------${RESET}"
				fi
				is_first=false
				format_header "###   ${action_upper} $(! $all_projects && echo "selected ")project:  $(format_project "$project_name")   ###"
			fi
			command_${action} "$project_name" || all_success=false
		done <<< "$projects_list"
	fi
	if ! $all_success; then return 1; fi
}

# Utility: Resolve '.' to the project whose PATH, data, or logs directory is the cwd or a parent directory.
resolve_dot_project_ref() {  # args: none, reads: $project_name $original_dir $PROJECTS_DIR $data_dir $logs_dir, sets: $project_name
	[ "$project_name" = "." ] || return 0

	local cwd env_file name proj_path candidate resolved matched_name matched_names matched_count parent
	cwd=$(readlink -f "$original_dir" 2>/dev/null) || cwd="$original_dir"
	[ "$cwd" != "/" ] && cwd="${cwd%/}"

	while true; do
		matched_name=""
		matched_names=""
		matched_count=0
		for env_file in "$PROJECTS_DIR"/*.env; do
			[ -f "$env_file" ] || continue
			name=$(basename "$env_file" .env)
			proj_path=$(read_env_value "PATH")
			proj_path=$(expand_tilde "$proj_path") || proj_path=""
			for candidate in "$proj_path" "${data_dir:+$data_dir/$name}" "${logs_dir:+$logs_dir/$name}"; do
				[ -n "$candidate" ] || continue
				resolved=$(readlink -f "$candidate" 2>/dev/null) || resolved="$candidate"
				[ "$resolved" != "/" ] && resolved="${resolved%/}"
				if [ "$resolved" = "$cwd" ]; then
					matched_count=$((matched_count + 1))
					matched_name="$name"
					matched_names+="${matched_names:+$'\n'}$name"
					break  # count each project only once
				fi
			done
		done
		if [ $matched_count -eq 1 ]; then
			project_name="$matched_name"
			return 0
		elif [ $matched_count -gt 1 ]; then
			format_error "Multiple projects have path, data, or logs directory $(format_path "$cwd"):"
			echo "$matched_names" 1>&2
			exit 1
		fi
		if [ "$cwd" = "/" ]; then
			break
		fi
		parent=$(dirname "$cwd")
		if [ "$parent" = "$cwd" ]; then
			break
		fi
		cwd="$parent"
	done

	format_error "No project found with path, data, or logs directory $(format_path "$original_dir") or any parent directory."
	exit 1
}

# Utility: Prompt the user to confirm multiple projects or error for single-project commands.
check_projects_arg() {  # args: $can_multiple $verb [$exact], reads: $project_name $option_quiet, sets: $project_name $all_projects $multiple_projects $projects_list
	local can_multiple="$1"
	local verb="$2"  # can be empty, then no confirmation is asked
	local exact="$3"  # "exact": full project names only (no '+', no '.'), used by remove
	local spec="$project_name"
	local all_names=$(ls -1 "$PROJECTS_DIR"/*.env 2>/dev/null | xargs -n1 basename -s .env)

	if [ "$exact" = "exact" ] && { [ -z "$spec" ] || [[ "$spec" == *[+.]* ]]; }; then
		format_error "Please specify full project name(s) without '+' or '.'!"
		exit 1
	fi

	if [ -z "$spec" ] || [ "$spec" = "+" ]; then  # No project name or exactly '+': all projects ('+' is the shortcut without confirmation)
		if [ -z "$all_names" ]; then
			format_error "No projects found in $(format_path "$PROJECTS_DIR")."
			exit 1
		fi
		if ! $can_multiple; then
			format_error "Please specify a project name!"
			exit 1
		fi
		all_projects=true
		multiple_projects=true
		projects_list="$all_names"
		local count_projects=$(echo "$projects_list" | wc -l)
		if ! $option_quiet && [ -n "$verb" ] && [ -z "$spec" ]; then
			echo "Found $count_projects projects: $(echo "$projects_list" | sed 's/$/,/' | tr '\n' ' ' | sed 's/, $//')"
			prompt_yes_no "Are you sure you want to $verb ALL $count_projects projects?" || { echo "Cancelled."; exit 0; }
		fi
	else  # Otherwise a comma-separated list (a single name is a list with one entry), each entry a name, a '+' wildcard, or '.'
		if [[ "$spec" == ,* ]] || [[ "$spec" == *, ]] || [[ "$spec" == *,,* ]] || [[ "$spec" =~ [[:space:]] ]]; then
			format_error "Separate project names with a comma and no spaces (e.g. 'foo,bar')."
			exit 1
		fi
		local segments segment matches
		local wildcard_expanded=false  # only a wildcard matching several projects asks for confirmation, explicit names are used as given
		IFS=',' read -ra segments <<< "$spec"
		projects_list=""
		for segment in "${segments[@]}"; do
			if [ "$segment" = "." ]; then
				project_name="."
				resolve_dot_project_ref
				matches="$project_name"
			elif [[ "$segment" == *+* ]]; then
				matches=$(echo "$all_names" | grep -E "^${segment//+/.*}$")
				if [ -z "$matches" ]; then
					format_error "No projects match pattern '$segment'!"
					exit 1
				fi
				[ $(echo "$matches" | wc -l) -gt 1 ] && wildcard_expanded=true
			elif [ -f "$PROJECTS_DIR/$segment.env" ]; then
				matches="$segment"
			else
				format_error "Project $(format_project "$segment") not found."
				exit 1
			fi
			projects_list+="${projects_list:+$'\n'}$matches"
		done
		projects_list=$(echo "$projects_list" | awk '!seen[$0]++')  # remove duplicates, keep order

		local count_list=$(echo "$projects_list" | wc -l)
		if [ $count_list -eq 1 ]; then
			project_name="$projects_list"
			multiple_projects=false
		else
			if ! $can_multiple; then
				format_error "'$spec' selects multiple projects:"
				echo "$projects_list" 1>&2
				exit 1
			fi
			multiple_projects=true
			if $wildcard_expanded && ! $option_quiet && [ -n "$verb" ]; then
				echo "Found $count_list matching projects (of $(echo "$all_names" | wc -l) total): $(echo "$projects_list" | sed 's/$/,/' | tr '\n' ' ' | sed 's/, $//')"
				prompt_yes_no "Are you sure you want to $verb these $count_list projects?" || { echo "Cancelled."; exit 0; }
			fi
		fi
	fi
}

original_args=("$@")
original_dir=$(pwd)
cd "$(dirname $(readlink -f "$0"))"
PROJECTS_DIR=$(readlink -f "$PROJECTS_DIR")
GLOBAL_PAT_FILE=$(readlink -f "$GLOBAL_PAT_FILE")
GLOBAL_CONFIG_FILE=$(readlink -f "$GLOBAL_CONFIG_FILE")

command=""
project_name=""
option_quiet=false
option_force=false
option_no_status_check=false
option_no_restart=false
option_internal_recursive=false
parameter_lines="f"
dc_args=()
checkout_ref=""

all_projects=false
multiple_projects=false
projects_list=""

exit_code=0

while [[ $# -gt 0 ]]; do
	case "$1" in
		-q|--quiet)
			option_quiet=true
			shift
			;;
		-f|--force)
			option_force=true
			shift
			;;
		-s|--no-status-check)
			option_no_status_check=true
			shift
			;;
		-r|--no-restart)
			option_no_restart=true
			shift
			;;
		-n|--number-of-lines)
			if [ "$2" = "f" ] || [ "$2" = "follow" ]; then
				parameter_lines="f"
			elif [[ "$2" =~ ^[0-9]+$ ]]; then
				parameter_lines="$2"
			else
				format_error "Line count must be a number or 'f'/'follow'!"
				exit 1
			fi
			shift 2
			;;
		--internal-recursive)
			option_internal_recursive=true
			shift
			;;
		-)
			if [ "$command" = "checkout" ] && [ -z "$checkout_ref" ]; then
				if [ -z "$project_name" ]; then
					format_error "Please specify a project name before '-'!"
					exit 1
				fi
				checkout_ref="-"
				shift
			else
				format_error "Unknown option: '$1'!"
				list_commands
				exit 1
			fi
			;;
		-*)
			format_error "Unknown option: '$1'!"
			list_commands
			exit 1
			;;
		*)
			if [ -z "$command" ]; then
				command="$1"
			elif [ -z "$project_name" ]; then
				project_name="$1"
				if [ "$command" = "dc" ]; then  # pass all remaining arguments unparsed to docker compose
					shift
					dc_args=("$@")
					break
				fi
			elif [ "$command" = "checkout" ] && [ -z "$checkout_ref" ]; then
				checkout_ref="$1"
			else
				format_error "Too many arguments: $1"
				list_commands
				exit 1
			fi
			shift
			;;
	esac
done

if [ "$command" = "help" ]; then
	show_help
	exit 0
fi

# Global settings: home directory for '~' expansion (HOME_DIR, otherwise the first parent of JeredMgr's directory that is a user's home directory), data and logs directories
home_dir=""
data_dir=""
logs_dir=""
if [ -f "$GLOBAL_CONFIG_FILE" ]; then
	home_dir=$(env_file="$GLOBAL_CONFIG_FILE" read_env_value "HOME_DIR")
	data_dir=$(env_file="$GLOBAL_CONFIG_FILE" read_env_value "DATA_DIR")
	logs_dir=$(env_file="$GLOBAL_CONFIG_FILE" read_env_value "LOGS_DIR")
fi
if [ -n "$home_dir" ]; then
	if [[ "$home_dir" != /* ]]; then
		format_error "HOME_DIR in $(format_path "$GLOBAL_CONFIG_FILE") must be an absolute path."
		exit 1
	fi
	home_dir_info="set in global config"
else
	home_dir_info="not set, using first parent of JeredMgr's directory that is a user's home directory"
	home_dirs=$(getent passwd 2>/dev/null | cut -d: -f6)
	dir=$(pwd)
	while [ "$dir" != "/" ]; do
		if grep -qxF "$dir" <<< "$home_dirs"; then
			home_dir="$dir"
			break
		fi
		dir=$(dirname "$dir")
	done
fi
# Relative DATA_DIR / LOGS_DIR are relative to JeredMgr's directory
if [ -n "$data_dir" ]; then
	data_dir=$(expand_tilde "$data_dir") || exit 1
	data_dir=$(readlink -m "$data_dir")
fi
if [ -n "$logs_dir" ]; then
	logs_dir=$(expand_tilde "$logs_dir") || exit 1
	logs_dir=$(readlink -m "$logs_dir")
fi

if [ -z "$command" ]; then
	echo "Welcome to JeredMgr ${BOLD}${GREEN}$VERSION${RESET}!"
	list_commands
	echo -e ""
	format_header "# Current global config ($(format_path "$GLOBAL_CONFIG_FILE")$([ -f "$GLOBAL_CONFIG_FILE" ] || echo " not present")):"
	# HOME_DIR styled like format_path, but not shown as '~', as that's what it defines
	echo -e "   $(format_variable "HOME_DIR"): $([ -n "$home_dir" ] && echo "${UNDERLINE}${DARKGRAY}$home_dir${RESET} ($home_dir_info)" || echo "${YELLOW}none${RESET} (not set and JeredMgr is not located inside a home directory, so '~' can't be used)")"
	echo -e "   $(format_variable "DATA_DIR"): $([ -n "$data_dir" ] && echo "$(format_path "$data_dir/<project-name>") (available as $(format_variable "JM_DATA_DIR") in $(format_path "docker-compose.yml"))" || echo "not set (no $(format_variable "JM_DATA_DIR") for projects)")"
	echo -e "   $(format_variable "LOGS_DIR"): $([ -n "$logs_dir" ] && echo "$(format_path "$logs_dir/<project-name>") (available as $(format_variable "JM_LOGS_DIR") in $(format_path "docker-compose.yml"))" || echo "not set (no $(format_variable "JM_LOGS_DIR") for projects)")"
	exit 0
fi

mkdir -p "$PROJECTS_DIR" || { format_error "Failed to create projects directory $(format_path "$PROJECTS_DIR")!"; exit 1; }
ensure_git_installed

case $command in
	add)
		# project name is optional on the command line, otherwise command_add will prompt for it
		command_add "$project_name" || exit_code=$?
		;;
	remove)
		# full project names only, comma-separated without spaces; no wildcard and no '.'
		check_projects_arg true "" exact || exit 1
		for_each_project "remove" || exit_code=$?
		;;
	list)
		check_projects_arg true "" || exit 1
		for_each_project "list" || exit_code=$?
		;;
	enable)
		check_projects_arg true "enable" || exit 1
		for_each_project "enable" || exit_code=$?
		;;
	disable)
		check_projects_arg true "disable" || exit 1
		for_each_project "disable" || exit_code=$?
		;;
	start)
		check_projects_arg true "start" || exit 1
		for_each_project "start" || exit_code=$?
		;;
	stop)
		check_projects_arg true "stop" || exit 1
		for_each_project "stop" || exit_code=$?
		;;
	restart)
		check_projects_arg true "restart" || exit 1
		for_each_project "restart" || exit_code=$?
		;;
	status)
		check_projects_arg true "check status of" || exit 1
		for_each_project "status" || exit_code=$?
		;;
	logs)
		check_projects_arg true "show logs for" || exit 1
		for_each_project "logs" || exit_code=$?
		;;
	path)
		check_projects_arg false "get path of" || exit 1
		command_path "$project_name" || exit_code=$?  # run directly to avoid printing headers
		;;
	path:data | path:logs)
		check_projects_arg false "" || exit 1
		command_path "$project_name" "${command#path:}" || exit_code=$?  # run directly to avoid printing headers
		;;
	config)
		check_projects_arg false "get config file of" || exit 1
		command_config "$project_name" || exit_code=$?  # run directly to avoid printing headers
		;;
	file)
		check_projects_arg false "get docker-compose/service file of" || exit 1
		command_file "$project_name" || exit_code=$?  # run directly to avoid printing headers
		;;
	shell)
		check_projects_arg false "open shell for" || exit 1
		for_each_project "shell" || exit_code=$?
		;;
	dc)
		check_projects_arg false "" || exit 1
		command_dc "$project_name" || exit_code=$?  # run directly to avoid printing headers
		;;
	update)
		if [ -z "$project_name" ] || [ "$project_name" = "+" ]; then  # First update manager script
			! $option_internal_recursive && format_header "###   SELF-UPDATE   ###"
			command_selfupdate || exit_code=$?
			echo -e "${DIM}----------------------------------------${RESET}"
		fi
		check_projects_arg true "update" || exit 1
		for_each_project "update" || exit_code=$?
		if [ -n "$dangling_docker_hashes" ]; then
			echo ""
			format_header "###   OBSOLETE DOCKER IMAGES   ###"
			echo "The following dangling docker images were found:"
			echo "$dangling_docker_images"
			! $option_quiet && prompt_yes_no "Do you want to remove them now?" && docker rmi -f $dangling_docker_hashes || echo "You can remove them later using ${BOLD}${DARKGRAY}\`docker rmi -f ${dangling_docker_hashes% }\`${RESET}"
		fi
		;;
	checkout)
		check_projects_arg false "" || exit 1
		for_each_project "checkout" || exit_code=$?
		;;
	sup | self-update)
		command_selfupdate || exit_code=$?
		;;
	*)
		format_error "Unknown command: '$command'!"
		echo ""
		list_commands
		exit 1
		;;
esac

exit $exit_code
