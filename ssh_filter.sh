#!/usr/bin/env bash

##### osync / obackup ssh command filter
##### This script should be located in /usr/local/bin in the remote system to sync / backup
##### It will filter the commands that can be run remotely via ssh.
##### Please chmod 755 and chown root:root this file

##### Any command that has env _REMOTE_TOKEN= with the corresponding token in it will be run
##### Any other command will return a "syntax error"
##### If no token is configured, commands with any token will be run, and a warning is written to ssh_filter.log
##### For details, see ssh_filter.log

##### The token is a second secret in addition to the ssh key. It does not restrict what a command that has the right token may do
##### Limit the remote user itself: use a dedicated user, file permissions and only the necessary commands in /etc/sudoers
##### Choose your own token (letters and digits only) instead of the one from the example configuration files

# BUILD=2026123101

## Allow sudo
## When set to false, only commands that directly contain sudo are refused. Scripts sent by osync / obackup can still use sudo
SUDO_EXEC=true

## Log all valid commands too
_DEBUG=false

## Set remote token in authorized_keys
if [ "$1" != "" ]; then
	_REMOTE_TOKEN="${1}"
fi

LOG_FILE="${HOME}/.ssh/ssh_filter.log"

function Log {
	DATE="$(date)"
	echo "$DATE - $1" >> "$LOG_FILE"
}

function Go {
	if [ "$_DEBUG" == true ]; then
		Log "Executing [$SSH_ORIGINAL_COMMAND]."
	fi
	eval "$SSH_ORIGINAL_COMMAND"
}

if [ "$_REMOTE_TOKEN" != "" ]; then
	# The trailing space makes sure the whole token matches
	allowedPattern="env _REMOTE_TOKEN=$_REMOTE_TOKEN "
else
	allowedPattern="env _REMOTE_TOKEN="
	noTokenMessage="No token configured in authorized_keys. Commands with any token will be executed."
	# Only log this once per log file
	if ! grep -F "$noTokenMessage" "$LOG_FILE" > /dev/null 2>&1; then
		Log "$noTokenMessage"
	fi
fi

case "${SSH_ORIGINAL_COMMAND}" in
	*"$allowedPattern"*)
		if [ "$SUDO_EXEC" != true ] && [[ $SSH_ORIGINAL_COMMAND == *"sudo "* ]]; then
			Log "Command [$SSH_ORIGINAL_COMMAND] contains sudo which is not allowed."
			echo "Syntax error unexpected end of file"
			exit 1
		fi
	Go
	;;
	*)
	Log "Command [$SSH_ORIGINAL_COMMAND] not allowed."
	echo "Syntax error near unexpected token"
	exit 1
	;;
esac
