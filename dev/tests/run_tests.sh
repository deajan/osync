#!/usr/bin/env bash

# osync test suite 2026122901


# Allows the following environment variables
# RUNNING_ON_GITHUB_ACTIONS=[true|false]
# SSH_PORT=22
# SKIP_REMOTE=[true|false]

## On Mac OSX, this needs to be run as root in order to use sudo without password
## From current terminal run sudo -s in order to get a new terminal as root

## On CYGWIN / MSYS, ACL and extended attributes aren't supported

# 4 tests:
# quicklocal
# quickremote (with ssh_filter.sh)
# conflocal
# confremote (with ssh_filter.sh)

# for each test
# 	files with spaces, subdirs
# 	largefileset (...large ?)
#	quickremote test with controlmaster enabled
# 	exclusions
# 	conflict resolution initiator with backups / multiple backups
# 	conflict resolution target with backups / multiple backups
# 	deletion propagation, failed deletion repropagation, skip deletion
#	symlink and broken symlink propagation and deletion
# 	replica lock checks
#	file attribute tests
# 	local / remote locking resume tests
#	conflict detection
#	timed execution tests

# function test
# WaitForTaskCompletion
# ParallelExec
# daemon mode tests for both config files

# on BSD, remount UFS with ACL support using mount -o acls /
# setfacl needs double ':' to be compatible with both linux and BSD
# setfacl -m o::rwx file

# On Windows 10 bash, we need to create host SSH keys first with ssh-keygen -A
# Then start ssh with service ssh start

# TODO, use copies of config file on each test function

if [ "$SKIP_REMOTE" = "" ]; then
	SKIP_REMOTE=false
	REMOTE_USER=root
fi

homedir=$(eval echo ~${REMOTE_USER})

# drupal servers are often unreachable for whetever reason or give 0 bytes files
#LARGE_FILESET_URL="http://ftp.drupal.org/files/projects/drupal-8.2.2.tar.gz"
LARGE_FILESET_URL="https://ftp.drupal.org/files/projects/drupal-11.0.10.tar.gz"

OSYNC_DIR="$(pwd)"
OSYNC_DIR=${OSYNC_DIR%%/dev*}
DEV_DIR="$OSYNC_DIR/dev"
TESTS_DIR="$DEV_DIR/tests"

# Fakeroot for install / uninstall and test of executables
FAKEROOT="${homedir}/osync_test_install"

CONF_DIR="$TESTS_DIR/conf"
LOCAL_CONF="local.conf"
REMOTE_CONF="remote.conf"
OLD_CONF="old.conf"
TMP_OLD_CONF="tmp.old.conf"

OSYNC_EXECUTABLE="$FAKEROOT/usr/local/bin/osync.sh"
OSYNC_DEV_EXECUTABLE="dev/n_osync.sh"
OSYNC_UPGRADE="upgrade-v1.0x-v1.3x.sh"
TMP_FILE="$DEV_DIR/tmp"


OSYNC_TESTS_DIR="${homedir}/osync-tests"
INITIATOR_DIR="$OSYNC_TESTS_DIR/initiator"
TARGET_DIR="$OSYNC_TESTS_DIR/target"
OSYNC_WORKDIR=".osync_workdir"
OSYNC_STATE_DIR="$OSYNC_WORKDIR/state"
OSYNC_DELETE_DIR="$OSYNC_WORKDIR/deleted"
OSYNC_BACKUP_DIR="$OSYNC_WORKDIR/backup"

# Later populated variables
OSYNC_VERSION=1.x.y
OSYNC_MIN_VERSION=x
OSYNC_IS_STABLE=maybe

PRIVKEY_NAME="id_rsa_local_osync_tests"
PUBKEY_NAME="${PRIVKEY_NAME}.pub"

function SetupSSH {
	echo "Setting up an ssh key to ${homedir}/.ssh/${PRIVKEY_NAME}"
	echo -e  'y\n'| ssh-keygen -t rsa -b 2048 -N "" -f "${homedir}/.ssh/${PRIVKEY_NAME}"



	SSH_AUTH_LINE="from=\"*\",no-port-forwarding,no-X11-forwarding,no-agent-forwarding,no-pty,command=\"$FAKEROOT/usr/local/bin/ssh_filter.sh SomeAlphaNumericToken9\" $(cat ${homedir}/.ssh/${PUBKEY_NAME})"
	echo "ls -alh ${homedir}"
	ls -alh "${homedir}"
	echo "ls -alh ${homedir}/.ssh"
	ls -alh "${homedir}/.ssh"

	if [ -f "${homedir}/.ssh/authorized_keys" ]; then
		if ! grep "$(cat ${homedir}/.ssh/${PUBKEY_NAME})" "${homedir}/.ssh/authorized_keys"; then
			echo "Adding auth line in authorized_keys file ${homedir}/.ssh/authorized_keys"
			echo "$SSH_AUTH_LINE" >> "${homedir}/.ssh/authorized_keys"
		fi
	else
		echo "Creating authorized_keys file ${homedir}/.ssh/authorized_keys"
		echo "$SSH_AUTH_LINE" >> "${homedir}/.ssh/authorized_keys"
	fi
	chmod 600 "${homedir}/.ssh/authorized_keys"

	# Add localhost to known hosts so self connect works
	if [ -z "$(ssh-keygen -F localhost)" ]; then
		ssh-keyscan -H localhost >> "${homedir}/.ssh/known_hosts"
	fi

	# Update remote conf files with SSH port and file id location
	sed -i.tmp 's#ssh://.*@localhost:[0-9]*/${HOME}/osync-tests/target#ssh://'$REMOTE_USER'@localhost:'$SSH_PORT'/'${homedir}'/osync-tests/target#' "$CONF_DIR/$REMOTE_CONF"
	sed -i.tmp2 's#SSH_RSA_PRIVATE_KEY="${HOME}/.ssh/id_rsa_local_osync_tests"#SSH_RSA_PRIVATE_KEY="'${homedir}'/.ssh/id_rsa_local_osync_tests"#' "$CONF_DIR/$REMOTE_CONF"

	echo "ls -alh ${homedir}/.ssh"
	ls -alh "${homedir}/.ssh"
	echo "cat ${homedir}/.ssh/authorized_keys" 
	cat "${homedir}/.ssh/authorized_keys"
	
	echo "###"
	echo "END SETUP SSH"
}

function RemoveSSH {
	echo "Now removing SSH keys"
	if [ -f "${homedir}/.ssh/id_rsa_local_osync_tests" ]; then
		echo "Restoring SSH authorized_keys file"
		sed -i.bak "s|.*$(cat "${homedir}/.ssh/id_rsa_local_osync_tests.pub")||g" "${homedir}/.ssh/authorized_keys"
		rm -f "${homedir}/.ssh/{id_rsa_local_osync_tests.pub,id_rsa_local_osync_tests}"
	fi
}

function DownloadLargeFileSet() {
	local destinationPath="${1}"

	cd "$OSYNC_DIR"
	if type wget > /dev/null 2>&1; then
		wget -q --no-check-certificate "$LARGE_FILESET_URL" > /dev/null
		assertEquals "Download [$LARGE_FILESET_URL] with wget." "0" $?
	elif type curl > /dev/null 2>&1; then
		curl -O -L "$LARGE_FILESET_URL" > /dev/null 2>&1
		assertEquals "Download [$LARGE_FILESET_URL] with curl." "0" $?
	fi

	tar xf "$(basename $LARGE_FILESET_URL)" -C "$destinationPath"
	assertEquals "Extract $(basename $LARGE_FILESET_URL)" "0" $?

	rm -f "$(basename $LARGE_FILESET_URL)"
}

function CreateOldFile () {
	local drive
	local filePath="${1}"
	local type="${2:-false}"

	if [ $type == true ]; then
		mkdir -p "$filePath"
	else
		mkdir -p "$(dirname $filePath)"
		touch "$filePath"
	fi

	assertEquals "touch [$filePath]" "0" $?

	# Get current drive
	drive=$(df "$OSYNC_DIR" | tail -1 | awk '{print $1}')

	# modify ctime on ext4 so osync thinks it has to delete the old files
	debugfs -w -R 'set_inode_field "'$filePath'" ctime 201001010101' $drive
	assertEquals "CreateOldFile [$filePath]" "0" $?

	# force update of inodes (ctimes)
	echo 3 > /proc/sys/vm/drop_caches
	assertEquals "Drop caches" "0" $?
}

function PrepareLocalDirs () {
	if [ -d "$OSYNC_TESTS_DIR" ]; then
		rm -rf "$OSYNC_TESTS_DIR"
	fi
	mkdir "$OSYNC_TESTS_DIR"
	mkdir "$INITIATOR_DIR"
	mkdir "$TARGET_DIR"
}

function oneTimeSetUp () {
	START_TIME=$SECONDS

	#echo "Running forced merge"
	#cd "${DEV_DIR}"
	#$SUDO_CMD ./merge.sh osync
	echo "Setting security for files"
	$SUDO_CMD find ${OSYNC_DIR} -exec chmod 755 {} \+ 

	echo "Show content of osync dir"
	ls -alh ${OSYNC_DIR}
	echo "Running install.sh from ${OSYNC_DIR}"
	$SUDO_CMD ${OSYNC_DIR}/install.sh --no-stats --prefix="${FAKEROOT}"
	source "$DEV_DIR/ofunctions.sh"

	# Fix default umask because of ACL test that expects 0022 when creating test files
	umask 0022

	GetLocalOS

	echo "Detected OS: $LOCAL_OS"

	# Set some travis related changes
	if [ "$RUNNING_ON_GITHUB_ACTIONS" == true ]; then
	echo "Running with GITHUB ACTIONS settings"
		#REMOTE_USER="runner"
		REMOTE_USER="root" # WIP
		homedir=$(eval echo ~${REMOTE_USER})
		RHOST_PING=false
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "REMOTE_3RD_PARTY_HOSTS" ""
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "REMOTE_HOST_PING" false

		SetConfFileValue "$CONF_DIR/$OLD_CONF" "REMOTE_3RD_PARTY_HOSTS" ""
		SetConfFileValue "$CONF_DIR/$OLD_CONF" "REMOTE_HOST_PING" false

	else
		echo "Running with local settings"
		REMOTE_USER="root"
		homedir=$(eval echo ~${REMOTE_USER})
		RHOST_PING=true
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "REMOTE_3RD_PARTY_HOSTS" "\"www.kernel.org www.google.com\""
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "REMOTE_HOST_PING" true

		SetConfFileValue "$CONF_DIR/$OLD_CONF" "REMOTE_3RD_PARTY_HOSTS" "\"www.kernel.org www.google.com\""
		SetConfFileValue "$CONF_DIR/$OLD_CONF" "REMOTE_HOST_PING" true
	fi


	# Fix test directories for Github actions
	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" INITIATOR_SYNC_DIR "\"${homedir}/osync-tests/initiator\""
	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" TARGET_SYNC_DIR "\"${homedir}/osync-tests/target\""

	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" INITIATOR_SYNC_DIR "\"${homedir}/osync-tests/initiator\""

	SetConfFileValue "$CONF_DIR/$OLD_CONF" MASTER_SYNC_DIR "\"${homedir}/osync-tests/initiator\""
	SetConfFileValue "$CONF_DIR/$OLD_CONF" SLAVE_SYNC_DIR "\"${homedir}/osync-tests/target\""


	# Get default ssh port from env
	if [ "$SSH_PORT" == "" ]; then
		SSH_PORT=22
		echo "Running with SSH_PORT=${SSH_PORT}"
	fi

	# Setup modes per test
	readonly __quickLocal=0
	readonly __quickRemote=1
	readonly __confLocal=2
	readonly __confRemote=3

	osyncParameters=()
	osyncParameters[$__quickLocal]="--initiator=$INITIATOR_DIR --target=$TARGET_DIR --instance-id=quicklocal --non-interactive"
	osyncParameters[$__confLocal]="$CONF_DIR/$LOCAL_CONF --non-interactive"

	osyncDaemonParameters=()

	readonly __local
	readonly __remote

	osyncDaemonParameters[$__local]="$CONF_DIR/$LOCAL_CONF --on-changes"

  # Do not check remote config on msys or cygwin since we don't have a local SSH server
	if [ "$LOCAL_OS" != "msys" ] && [ "$LOCAL_OS" != "Cygwin" ] && [ $SKIP_REMOTE != true ]; then
		osyncParameters[$__quickRemote]="--initiator=$INITIATOR_DIR --target=ssh://localhost:$SSH_PORT/$TARGET_DIR --rsakey=${homedir}/.ssh/id_rsa_local_osync_tests --instance-id=quickremote --remote-token=SomeAlphaNumericToken9 --non-interactive"
		osyncParameters[$__confRemote]="$CONF_DIR/$REMOTE_CONF --non-interactive"

		osyncDaemonParameters[$__remote]="$CONF_DIR/$REMOTE_CONF --on-changes"

		SetupSSH
	fi

	#TODO: Assuming that macos has the same syntax than bsd here
	if [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
		SUDO_CMD=""
	elif [ "$LOCAL_OS" == "BSD" ] || [ "$LOCAL_OS" == "MacOSX" ]; then
		SUDO_CMD=""
		IMMUTABLE_ON_CMD="chflags schg"
		IMMUTABLE_OFF_CMD="chflags noschg"
	else
		IMMUTABLE_ON_CMD="chattr +i"
		IMMUTABLE_OFF_CMD="chattr -i"
		SUDO_CMD="sudo"
	fi

	# Get osync version
	OSYNC_VERSION=$(GetConfFileValue "$OSYNC_DIR/$OSYNC_DEV_EXECUTABLE" "PROGRAM_VERSION")
	OSYNC_VERSION="${OSYNC_VERSION##*=}"
	OSYNC_MIN_VERSION="${OSYNC_VERSION:2:1}"

	OSYNC_IS_STABLE=$(GetConfFileValue "$OSYNC_DIR/$OSYNC_DEV_EXECUTABLE" "IS_STABLE")

	echo "Running with $OSYNC_VERSION ($OSYNC_MIN_VERSION) STABLE=$OSYNC_IS_STABLE"

	# Be sure to set default values for config files which can be incoherent if tests gets aborted
	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "SKIP_DELETION" ""
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "SKIP_DELETION" ""

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "COPY_SYMLINKS" false
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "COPY_SYMLINKS" false

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "CONFLICT_BACKUP_MULTIPLE" false
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "CONFLICT_BACKUP_MULTIPLE" false

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "FORCE_STRANGER_LOCK_RESUME" false
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "FORCE_STRANGER_LOCK_RESUME" false

	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "SOFT_MAX_EXEC_TIME" "7200"
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "HARD_MAX_EXEC_TIME" "10600"

}

function oneTimeTearDown () {

	# Set osync version stable flag back to origin
	#SetConfFileValue "$OSYNC_DIR/osync.sh" "IS_STABLE" "$OSYNC_IS_STABLE"

	if [ "$SKIP_REMOTE" != true ]; then
		RemoveSSH
	fi

	#TODO: uncomment this when dev is done
	#rm -rf "$OSYNC_TESTS_DIR"
	rm -f "$TMP_FILE"

	cd "$OSYNC_DIR"
	echo ""
	echo "Uninstalling osync from $FAKEROOT"
	$SUDO_CMD ./install.sh --remove --no-stats --prefix="$FAKEROOT"
	res=$?
	assertTrue "Uninstall failed" '[ $res -eq 0 -o $res -eq 2 ]'

	ELAPSED_TIME=$((SECONDS-START_TIME))
	echo "It took $ELAPSED_TIME seconds to run these tests."
}

function setUp () {
	rm -rf "$INITIATOR_DIR"
	rm -rf "$TARGET_DIR"
}

function test_SSH {
	# Make sure we have SSH on your test server
	# This has become kind of tricky on github actions servers
	echo "Testing SSH"

	failure=false

	# Testing as "remote user"
	echo "ls -alh ${homedir}/.ssh"
	ls -alh "${homedir}/.ssh"

	echo "Running SSH test as ${REMOTE_USER}"
	# SSH_PORT and SSH_USER are set by oneTimeSetup
	$SUDO_CMD ssh -i "${homedir}/.ssh/${PRIVKEY_NAME}" -p $SSH_PORT ${REMOTE_USER}@localhost "env _REMOTE_TOKEN=SomeAlphaNumericToken9 echo \"Remotely:\"; whoami; echo \"TEST OK\""
	if [ $? -ne 0 ]; then
		echo "SSH test failed"
		failure=true
	fi

	# Testing as current user
	#echo "ls -alh ${homedir}/.ssh"
	#ls -alh "${homedir}/.ssh"
	
	#echo "Running SSH test as $(whoami)"
	#$SUDO_CMD ssh -i "${homedir}/.ssh/${PRIVKEY_NAME}" -p $SSH_PORT $(whoami)@localhost "env _REMOTE_TOKEN=SomeAlphaNumericToken9 echo \"Remotely:\"; whoami; echo \"TEST OK\""
	#if [ $? -ne 0 ]; then
	#	echo "SSH test failed"
	#	failure=true
	#fi
	
	if [ $failure == true ]; then
		exit 1 # Try to see if we can abort all tests
		assertEquals "Test SSH failed" false $failure
	fi
}

# This test has to be done everytime in order for osync executable to be fresh
function test_Merge () {
	cd "$DEV_DIR"
	./merge.sh osync
	assertEquals "Merging code" "0" $?

	#WIP use debug code
	alias cp=cp
	cp "$DEV_DIR/debug_osync.sh" "$OSYNC_DIR/osync.sh"

	cd "$OSYNC_DIR"

	echo ""
	echo "Installing osync to $FAKEROOT"
	$SUDO_CMD ./install.sh --no-stats --prefix="$FAKEROOT"

	# Set osync version to stable while testing to avoid warning message
	# Don't use SetConfFileValue here since for whatever reason Travis does not like creating a sed temporary file in $FAKEROOT

	if [ "$RUNNING_ON_GITHUB_ACTIONS" == true ]; then
		$SUDO_CMD sed -i.tmp 's/^IS_STABLE=.*/IS_STABLE=true/' "$OSYNC_EXECUTABLE"
	else
		sed -i.tmp 's/^IS_STABLE=.*/IS_STABLE=true/' "$OSYNC_EXECUTABLE"
	fi
	#SetConfFileValue "$OSYNC_EXECUTABLE" "IS_STABLE" true


	assertEquals "Install failed" "0" $?
}

function test_LargeFileSet () {
	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"

		PrepareLocalDirs
		DownloadLargeFileSet "$INITIATOR_DIR"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "LargeFileSet test with parameters [$i]." "0" $?

		[ -d "$INITIATOR_DIR/$OSYNC_STATE_DIR" ]
		assertEquals "Initiator state dir exists" "0" $?

		[ -d "$TARGET_DIR/$OSYNC_STATE_DIR" ]
		assertEquals "Target state dir exists" "0" $?
	done
}

function test_controlMaster () {
	cd "$OSYNC_DIR"

	PrepareLocalDirs
	echo "Running with parameters ${osyncParameters[$__quickRemote]} --ssh-controlmaster"
	REMOTE_HOST_PING=$REMOTE_PING $OSYNC_EXECUTABLE ${osyncParameters[$__quickRemote]} --ssh-controlmaster
	assertEquals "Running quick remote test with controlmaster enabled." "0" $?
}

function test_Exclusions () {
	# Will sync except php files
	# RSYNC_EXCLUDE_PATTERN="*.php" is set at runtime for quicksync and in config files for other runs

	local numberOfPHPFiles
	local numberOfExcludedFiles
	local numberOfInitiatorFiles
	local numberOfTargetFiles

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"

		PrepareLocalDirs
		DownloadLargeFileSet "$INITIATOR_DIR"

		numberOfPHPFiles=$(find "$INITIATOR_DIR" ! -wholename "$INITIATOR_DIR/$OSYNC_WORKDIR*" -name "*.php" | wc -l)

		REMOTE_HOST_PING=$RHOST_PING RSYNC_EXCLUDE_PATTERN="*.php" $OSYNC_EXECUTABLE $i
		assertEquals "Exclusions with parameters [$i]." "0" $?

		numberOfInitiatorFiles=$(find "$INITIATOR_DIR" ! -wholename "$INITIATOR_DIR/$OSYNC_WORKDIR*" | wc -l)
		numberOfTargetFiles=$(find "$TARGET_DIR" ! -wholename "$TARGET_DIR/$OSYNC_WORKDIR*" | wc -l)
		numberOfExcludedFiles=$((numberOfInitiatorFiles-numberOfTargetFiles))

		assertEquals "Number of php files: $numberOfPHPFiles - Number of excluded files: $numberOfExcludedFiles" $numberOfPHPFiles $numberOfExcludedFiles
	done
}

function test_Deletetion () {
	local iFile1="$INITIATOR_DIR/i fic"
	local iFile2="$INITIATOR_DIR/i foc (something)"
	local tFile1="$TARGET_DIR/t fic"
	local tFile2="$TARGET_DIR/t foc [nothing]"


	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"

		PrepareLocalDirs
		touch "$iFile1"
		touch "$iFile2"
		touch "$tFile1"
		touch "$tFile2"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First deletion run with parameters [$i]." "0" $?

		rm -f "$iFile1"
		rm -f "$tFile1"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Second deletion run with parameters [$i]." "0" $?

		[ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/$(basename $iFile1)" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$(basename $iFile1)] has been soft deleted on target" "0" $?
		[ -f "$iFile1" ]
		assertEquals "File [$iFile1] is still in initiator" "1" $?

		# The variable substitution is not the best comprehensible code
		[ -f "${iFile1/$INITIATOR_DIR/TARGET_DIR}" ]
		assertEquals "File [${iFile1/$INITIATOR_DIR/TARGET_DIR}] is still in target" "1" $?

		[ -f "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$(basename $tFile1)" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$(basename $tFile1)] has been soft deleted on initiator" "0" $?
		[ -f "$tFile1" ]
		assertEquals "File [$tFile1] is still in target" "1" $?

		[ -f "${tFile1/$TARGET_DIR/INITIATOR_DIR}" ]
		assertEquals "File [${tFile1/$TARGET_DIR/INITIATOR_DIR}] is still in initiator" "1" $?
	done
}

function test_MissingWorkdir () {
	local stateFiles

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		mkdir "$INITIATOR_DIR/dir"
		echo "1" > "$INITIATOR_DIR/dir/file1"
		echo "2" > "$INITIATOR_DIR/file2"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First run with parameters [$i]." "0" $?

		# Emptied target, as if its disk was not mounted
		rm -rf "$TARGET_DIR"
		mkdir "$TARGET_DIR"

		# Run twice, since a first refused run must not make the second one pass. A dry initialization must not either
		for option in "" "--initialize --dry" ""; do
			REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i $option
			assertEquals "Emptied target must be refused with parameters [$i $option]." "1" $?
			[ -f "$INITIATOR_DIR/dir/file1" ] && [ -f "$INITIATOR_DIR/file2" ]
			assertEquals "Initiator files must be kept" "0" $?
			assertEquals "Nothing must be created in the emptied target" "" "$(ls -A "$TARGET_DIR")"
		done

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --initialize
		assertEquals "Initialize with parameters [$i]." "0" $?

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Run after initialize with parameters [$i]." "0" $?

		for replica in "$INITIATOR_DIR" "$TARGET_DIR"; do
			[ -f "$replica/dir/file1" ] && [ -f "$replica/file2" ]
			assertEquals "All files must exist in [$replica]" "0" $?
		done

		# Normal deletions must still be propagated
		rm -f "$INITIATOR_DIR/file2"
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Deletion run with parameters [$i]." "0" $?
		[ ! -f "$TARGET_DIR/file2" ]
		assertEquals "Deletion must be propagated to target" "0" $?
	done

	# Emptied initiator can only be detected when its state directory is stored elsewhere
	cd "$OSYNC_DIR"
	PrepareLocalDirs
	stateFiles="$OSYNC_TESTS_DIR/initiator-state"
	echo "1" > "$INITIATOR_DIR/file1"
	$OSYNC_EXECUTABLE ${osyncParameters[$__quickLocal]} --initiator-state-dir="$stateFiles"
	assertEquals "First run with custom initiator state dir" "0" $?
	rm -rf "$INITIATOR_DIR"
	mkdir "$INITIATOR_DIR"
	$OSYNC_EXECUTABLE ${osyncParameters[$__quickLocal]} --initiator-state-dir="$stateFiles"
	assertEquals "Emptied initiator must be refused" "1" $?
	[ -f "$TARGET_DIR/file1" ]
	assertEquals "Target file must be kept" "0" $?
	assertEquals "Nothing must be created in the emptied initiator" "" "$(ls -A "$INITIATOR_DIR")"
}

function test_MissingWorkdirOneWay () {
	local syncType
	local source
	local destination
	local emptied
	local i

	# Config files set their own SYNC_TYPE, so use quick sync parameters only
	for i in "${osyncParameters[$__quickLocal]}" "${osyncParameters[$__quickRemote]}"; do
		if [ "$i" == "" ]; then
			continue
		fi
		for syncType in initiator2target target2initiator; do
			if [ $syncType == "initiator2target" ]; then
				source="$INITIATOR_DIR"
				destination="$TARGET_DIR"
			else
				source="$TARGET_DIR"
				destination="$INITIATOR_DIR"
			fi

			for emptied in "$source" "$destination"; do
				# The initiator state files are lost with an emptied initiator, which is then just filled again as destination
				if [ "$emptied" == "$destination" ] && [ $syncType == "target2initiator" ]; then
					continue
				fi

				cd "$OSYNC_DIR"
				PrepareLocalDirs
				echo "1" > "$source/file1"

				REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --sync-type=$syncType
				assertEquals "First $syncType run with parameters [$i]." "0" $?
				REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --sync-type=$syncType
				assertEquals "Second $syncType run with parameters [$i]." "0" $?
				[ -f "$destination/file1" ]
				assertEquals "File must be synchronized" "0" $?

				rm -rf "$emptied"
				mkdir "$emptied"

				# Run twice, since a first refused run must not make the second one pass
				for option in "" "--dry" ""; do
					REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --sync-type=$syncType $option
					assertEquals "Emptied [$emptied] must be refused in $syncType mode with parameters [$i $option]." "1" $?
					assertEquals "Nothing must be created in the emptied replica" "" "$(ls -A "$emptied")"
				done

				if [ "$emptied" == "$source" ]; then
					[ -f "$destination/file1" ]
					assertEquals "Destination file must be kept" "0" $?
					# Restore source
					echo "1" > "$source/file1"
				fi

				REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --sync-type=$syncType --initialize
				assertEquals "Initialize in $syncType mode with parameters [$i]." "0" $?
				REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --sync-type=$syncType
				assertEquals "Run after initialize in $syncType mode with parameters [$i]." "0" $?
				[ -f "$source/file1" ] && [ -f "$destination/file1" ]
				assertEquals "File must exist in both replicas" "0" $?
			done
		done
	done
}

function test_deletion_failure () {
	if [ "$LOCAL_OS" == "WinNT10" ] || [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
		echo "Skipping deletion failure test as Win10 does not have chattr  support."
		return 0
	fi

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"

		PrepareLocalDirs

		DirA="some directory with spaces"
		DirB="another directoy/and sub directory"

		mkdir -p "$INITIATOR_DIR/$DirA"
		mkdir -p "$TARGET_DIR/$DirB"

		FileA="$DirA/File A"
		FileB="$DirB/File B"

		touch "$INITIATOR_DIR/$FileA"
		touch "$TARGET_DIR/$FileB"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First deletion run with parameters [$i]." "0" $?

		rm -f "$INITIATOR_DIR/$FileA"
		rm -f "$TARGET_DIR/$FileB"

		# Prevent files from being deleted
		$SUDO_CMD $IMMUTABLE_ON_CMD "$TARGET_DIR/$FileA"
		$SUDO_CMD $IMMUTABLE_ON_CMD "$INITIATOR_DIR/$FileB"

		# This shuold fail with exitcode 1
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Second deletion run with parameters [$i]." "1" $?

		# standard file tests
		[ -f "$TARGET_DIR/$FileA" ]
		assertEquals "File [$TARGET_DIR/$FileA] is still present in replica dir." "0" $?
		[ ! -f "$TARGET_DIR/$OSYNC_DELETE_DIR/$FileA" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$FileA] is not present in deletion dir." "0" $?

		[ -f "$INITIATOR_DIR/$FileB" ]
		assertEquals "File [$INITIATOR_DIR/$FileB] is still present in replica dir." "0" $?
		[ ! -f "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileB" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileB] is not present in deletion dir." "0" $?

		# Allow files from being deleted
		$SUDO_CMD $IMMUTABLE_OFF_CMD "$TARGET_DIR/$FileA"
		$SUDO_CMD $IMMUTABLE_OFF_CMD "$INITIATOR_DIR/$FileB"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --verbose
		assertEquals "Third deletion run with parameters [$i]." "0" $?

		[ ! -f "$TARGET_DIR/$FileA" ]
		assertEquals "File [$TARGET_DIR/$FileA] is still present in replica dir." "0" $?
		[ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/$FileA" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$FileA] is not present in deletion dir." "0" $?

		[ ! -f "$INITIATOR_DIR/$FileB" ]
		assertEquals "File [$INITIATOR_DIR/$FileB] is still present in replica dir." "0" $?
		[ -f "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileB" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileB] is not present in deletion dir." "0" $?
	done
}

function test_DeletionRetry () {
	local dir
	local file
	local run

	# Failed deletions must neither block the sync nor be forgotten
	# Tests may run as root, which can delete everything. Soft deletions to /proc fail even for root
	if [ ! -d /proc/1 ]; then
		echo "Skipping deletion retry test without /proc."
		return 0
	fi

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		mkdir -p "$INITIATOR_DIR/dir one" "$INITIATOR_DIR/dir two"
		for file in "dir one/undeletable" "dir one/recreated" "dir two/undeletable" "zz1" "zz2" "keep"; do
			echo "content" > "$INITIATOR_DIR/$file"
		done

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First run with parameters [$i]." "0" $?

		mkdir -p "$TARGET_DIR/$OSYNC_DELETE_DIR" "$INITIATOR_DIR/$OSYNC_DELETE_DIR"
		ln -s /proc/1 "$TARGET_DIR/$OSYNC_DELETE_DIR/dir one"
		ln -s /proc/1 "$INITIATOR_DIR/$OSYNC_DELETE_DIR/dir two"

		# The last deletion on each replica succeeds
		rm -f "$INITIATOR_DIR/dir one/undeletable" "$INITIATOR_DIR/dir one/recreated" "$INITIATOR_DIR/zz1"
		rm -f "$TARGET_DIR/dir two/undeletable" "$TARGET_DIR/zz2"

		for run in 1 2 3; do
			echo "new" > "$INITIATOR_DIR/newOnInitiator$run"
			echo "new" > "$TARGET_DIR/newOnTarget$run"
			if [ $run -eq 2 ]; then
				# Files created again must be synchronized at once instead of being deleted
				echo "recreated" > "$INITIATOR_DIR/dir one/recreated"
			fi

			REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "Run [$run] with failing deletions with parameters [$i]." "1" $?

			[ -f "$TARGET_DIR/newOnInitiator$run" ] && [ -f "$INITIATOR_DIR/newOnTarget$run" ]
			assertEquals "New files must be synchronized on run [$run] despite failing deletions" "0" $?
			[ ! -e "$INITIATOR_DIR/dir one/undeletable" ] && [ ! -e "$TARGET_DIR/dir two/undeletable" ]
			assertEquals "Deleted files must not come back on run [$run]" "0" $?
			[ -f "$TARGET_DIR/dir one/undeletable" ] && [ -f "$INITIATOR_DIR/dir two/undeletable" ]
			assertEquals "Deletions should have failed on run [$run]" "0" $?
			[ ! -e "$TARGET_DIR/zz1" ] && [ ! -e "$INITIATOR_DIR/zz2" ]
			assertEquals "Other files must be deleted on run [$run]" "0" $?
			if [ $run -ge 2 ]; then
				assertEquals "File [recreated] must be synchronized on run [$run]" "recreated" "$(cat "$TARGET_DIR/dir one/recreated")"
			fi
		done

		rm -f "$TARGET_DIR/$OSYNC_DELETE_DIR/dir one" "$INITIATOR_DIR/$OSYNC_DELETE_DIR/dir two"
		for run in 4 5; do
			REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "Run [$run] with working deletions with parameters [$i]." "0" $?
			for dir in "$INITIATOR_DIR" "$TARGET_DIR"; do
				[ ! -e "$dir/dir one/undeletable" ] && [ ! -e "$dir/dir two/undeletable" ]
				assertEquals "Files must finally be deleted in [$dir] on run [$run]" "0" $?
				assertEquals "File [recreated] must be kept in [$dir]" "recreated" "$(cat "$dir/dir one/recreated")"
			done
		done
	done
}

function test_skip_deletion () {
	local modes

	if [ "$OSYNC_MIN_VERSION" == "1" ]; then
		echo "Skipping SkipDeletion test because it wasn't implemented in osync v1.1."
		return 0
	fi

	# TRAVIS SPECIFIC - time limitation
	if [ "$RUNNING_ON_GITHUB_ACTIONS" != true ]; then
		modes=('initiator' 'target' 'initiator,target')
	else
		modes=('target')
	fi

	for mode in "${modes[@]}"; do

		SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "SKIP_DELETION" "$mode"
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "SKIP_DELETION" "$mode"

		for i in "${osyncParameters[@]}"; do
			cd "$OSYNC_DIR"
			PrepareLocalDirs

			DirA="another/one/bites/ de_dust"
			DirB="phantom of /the opera"

			mkdir -p "$INITIATOR_DIR/$DirA"
			mkdir -p "$TARGET_DIR/$DirB"

			FileA="$DirA/Iron Rhapsody"
			FileB="$DirB/Bohemian Maiden"

			touch "$INITIATOR_DIR/$FileA"
			touch "$TARGET_DIR/$FileB"

			# First run
			REMOTE_HOST_PING=$RHOST_PING SKIP_DELETION="$mode" $OSYNC_EXECUTABLE $i
			assertEquals "First deletion run with parameters [$i]." "0" $?

			rm -f "$INITIATOR_DIR/$FileA"
			rm -f "$TARGET_DIR/$FileB"

			# Second run
			REMOTE_HOST_PING=$RHOST_PING SKIP_DELETION="$mode" $OSYNC_EXECUTABLE $i
			assertEquals "First deletion run with parameters [$i]." "0" $?

			if [ "$mode" == "initiator" ]; then
				[ -f "$TARGET_DIR/$FileA" ]
				assertEquals "File [$TARGET_DIR/$FileA] still exists in mode $mode." "1" $?
				[ -f "$INITIATOR_DIR/$FileB" ]
				assertEquals "File [$INITIATOR_DIR/$FileB still exists in mode $mode." "0" $?

			elif [ "$mode" == "target" ]; then
				[ -f "$TARGET_DIR/$FileA" ]
				assertEquals "File [$TARGET_DIR/$FileA] still exists in mode $mode." "0" $?
				[ -f "$INITIATOR_DIR/$FileB" ]
				assertEquals "File [$INITIATOR_DIR/$FileB still exists in mode $mode." "1" $?


			elif [ "$mode" == "initiator,target" ]; then
				[ -f "$TARGET_DIR/$FileA" ]
				assertEquals "File [$TARGET_DIR/$FileA] still exists in mode $mode." "0" $?
				[ -f "$INITIATOR_DIR/$FileB" ]
				assertEquals "File [$INITIATOR_DIR/$FileB still exists in mode $mode." "0" $?
			else
				assertEquals "Bogus skip deletion mode" "0" "1"
			fi
		done
	done

	# Set original values back
	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "SKIP_DELETION" ""
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "SKIP_DELETION" ""
}

function test_handle_symlinks () {
	if [ "$OSYNC_MIN_VERSION" == "1" ]; then
		echo "Skipping symlink tests as osync v1.1x didn't handle this."
		return 0
	fi

	if [ "$LOCAL_OS" == "msys" ]; then
		echo "Skipping symlink tests because msys handles them strangely or not at all."
		return 0
	fi

	# Check with and without copySymlinks
	copySymlinks=false

	echo "Running with COPY_SYMLINKS=$copySymlinks"

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "COPY_SYMLINKS" "$copySymlinks"
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "COPY_SYMLINKS" "$copySymlinks"

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"

		PrepareLocalDirs

		DirA="some directory with spaces"
		DirB="another directoy/and sub directory"

		mkdir -p "$INITIATOR_DIR/$DirA"
		mkdir -p "$TARGET_DIR/$DirB"

		FileA="$DirA/File A"
		FileB="$DirB/File B"
		FileAL="$DirA/File A symlink"
		FileBL="$DirB/File B symlink"

		# Create symlinks
		touch "$INITIATOR_DIR/$FileA"
		touch "$TARGET_DIR/$FileB"
		ln -s "$INITIATOR_DIR/$FileA" "$INITIATOR_DIR/$FileAL"
		ln -s "$TARGET_DIR/$FileB" "$TARGET_DIR/$FileBL"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First symlink run with parameters [$i]." "0" $?

		# Delete symlinks
		rm -f "$INITIATOR_DIR/$FileAL"
		rm -f "$TARGET_DIR/$FileBL"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Second symlink deletion run with parameters [$i]." "0" $?

		# symlink deletion propagation
		[ ! -L "$TARGET_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$FileAL] is still present in replica dir." "0" $?
		[ -L "$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL] is not present in deletion dir." "0" $?
		[ ! -L "$INITIATOR_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$FileBL] is still present in replica dir." "0" $?
		[ -L "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL] is not present in deletion dir." "0" $?

		# Create broken symlinks and propagate them
		ln -s "$INITIATOR_DIR/$FileA" "$INITIATOR_DIR/$FileAL"
		ln -s "$TARGET_DIR/$FileB" "$TARGET_DIR/$FileBL"
		rm -f "$INITIATOR_DIR/$FileA"
		rm -f "$TARGET_DIR/$FileB"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Third broken symlink run with parameters [$i]." "0" $?

		[ -L "$TARGET_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$FileAL] is present in replica dir." "0" $?

		[ -L "$INITIATOR_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$FileBL] is present in replica dir." "0" $?

		# Check broken symlink deletion propagation
		rm -f "$INITIATOR_DIR/$FileAL"
		rm -f "$TARGET_DIR/$FileBL"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Fourth symlink deletion run with parameters [$i]." "0" $?

		[ ! -L "$TARGET_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$FileAL] is still present in replica dir." "0" $?
		[ -L "$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL] is not present in deletion dir." "0" $?
		[ ! -L "$INITIATOR_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$FileBL] is still present in replica dir." "0" $?
		[ -L "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL] is not present in deletion dir." "0" $?
	done

	# TRAVIS SPECIFIC - time limitation
	if [ "$RUNNING_ON_GITHUB_ACTIONS" != true ]; then
		return 0
	fi

	# Check with and without copySymlinks
	copySymlinks=true

	echo "Running with COPY_SYMLINKS=$copySymlinks"

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "COPY_SYMLINKS" "$copySymlinks"
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "COPY_SYMLINKS" "$copySymlinks"

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"

		PrepareLocalDirs

		DirA="some directory with spaces"
		DirB="another directoy/and sub directory"

		mkdir -p "$INITIATOR_DIR/$DirA"
		mkdir -p "$TARGET_DIR/$DirB"

		FileA="$DirA/File A"
		FileB="$DirB/File B"
		FileAL="$DirA/File A symlink"
		FileBL="$DirB/File B symlink"

		# Create symlinks
		touch "$INITIATOR_DIR/$FileA"
		touch "$TARGET_DIR/$FileB"
		ln -s "$INITIATOR_DIR/$FileA" "$INITIATOR_DIR/$FileAL"
		ln -s "$TARGET_DIR/$FileB" "$TARGET_DIR/$FileBL"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First symlink run with parameters [$i]." "0" $?

		# Delete symlinks
		rm -f "$INITIATOR_DIR/$FileAL"
		rm -f "$TARGET_DIR/$FileBL"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Second symlink deletion run with parameters [$i]." "0" $?

		# symlink deletion propagation
		[ ! -f "$TARGET_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$FileAL] is still present in replica dir." "0" $?
		[ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL] is not present in deletion dir." "0" $?
		[ ! -f "$INITIATOR_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$FileBL] is still present in replica dir." "0" $?
		[ -f "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL] is not present in deletion dir." "0" $?

		# Create broken symlinks and propagate them
		ln -s "$INITIATOR_DIR/$FileA" "$INITIATOR_DIR/$FileAL"
		ln -s "$TARGET_DIR/$FileB" "$TARGET_DIR/$FileBL"
		rm -f "$INITIATOR_DIR/$FileA"
		rm -f "$TARGET_DIR/$FileB"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Third broken symlink run with parameters should fail [$i]." "1" $?

		[ ! -f "$TARGET_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$FileAL] is present in replica dir." "0" $?

		[ ! -f "$INITIATOR_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$FileBL] is present in replica dir." "0" $?

		# Check broken symlink deletion propagation
		rm -f "$INITIATOR_DIR/$FileAL"
		rm -f "$TARGET_DIR/$FileBL"

		COPY_SYMLINKS=$copySymlinks REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Fourth symlink deletion run should resume with parameters [$i]." "0" $?

		[ ! -f "$TARGET_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$FileAL] is still present in replica dir." "0" $?
		[ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$FileAL] is not present in deletion dir." "0" $?
		[ ! -f "$INITIATOR_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$FileBL] is still present in replica dir." "0" $?
		[ -f "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileBL] is not present in deletion dir." "0" $?
	done
}

function test_IncompleteFileList () {
	local side
	local other

	# Tests may run as root, which can read everything. Use a symlink with a missing referent and COPY_SYMLINKS=true, which cannot be listed even by root
	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "COPY_SYMLINKS" true
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "COPY_SYMLINKS" true

	for i in "${osyncParameters[@]}"; do
		for side in "$INITIATOR_DIR" "$TARGET_DIR"; do
			if [ "$side" == "$INITIATOR_DIR" ]; then
				other="$TARGET_DIR"
			else
				other="$INITIATOR_DIR"
			fi

			cd "$OSYNC_DIR"
			PrepareLocalDirs
			echo "content" > "$side/link"
			echo "1" > "$side/file1"
			echo "2" > "$side/file2"

			COPY_SYMLINKS=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "First run with parameters [$i]." "0" $?
			[ -f "$other/link" ]
			assertEquals "File [$other/link] must be synchronized" "0" $?

			rm -f "$side/link"
			ln -s "$OSYNC_TESTS_DIR/missing" "$side/link"
			COPY_SYMLINKS=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "Incomplete list of [$side] must be refused with parameters [$i]." "1" $?
			[ -f "$other/link" ]
			assertEquals "File [$other/link] must not be considered as deleted" "0" $?

			# Deletions made on both replicas before the next run must not be missed
			rm -f "$other/file1"
			rm -f "$side/file2"
			rm -f "$side/link"
			echo "content" > "$side/link"
			COPY_SYMLINKS=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "Run with complete list again with parameters [$i]." "0" $?
			[ -f "$other/link" ] && [ -f "$side/link" ]
			assertEquals "File [link] must exist in both replicas" "0" $?
			[ ! -f "$side/file1" ] && [ ! -f "$other/file1" ]
			assertEquals "Deletion made on [$other] must be propagated" "0" $?
			[ ! -f "$side/file2" ] && [ ! -f "$other/file2" ]
			assertEquals "Deletion made on [$side] must be propagated" "0" $?
		done
	done

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "COPY_SYMLINKS" false
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "COPY_SYMLINKS" false
}

function test_Alerts () {
	local option
	local conf

	# Warnings raised in subprocesses or on the remote side must be reflected in the exit code

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		echo "1" > "$INITIATOR_DIR/file1"

		for conf in "$LOCAL_CONF" "$REMOTE_CONF"; do
			SetConfFileValue "$CONF_DIR/$conf" "MINIMUM_SPACE" 999999999999999
		done
		MINIMUM_SPACE=999999999999999 REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Low disk space must be reported as warning with parameters [$i]." "2" $?
		[ -f "$TARGET_DIR/file1" ]
		assertEquals "File [$TARGET_DIR/file1] must be synchronized despite the warning" "0" $?

		for conf in "$LOCAL_CONF" "$REMOTE_CONF"; do
			SetConfFileValue "$CONF_DIR/$conf" "MINIMUM_SPACE" 10240
		done
		rm -f "$INITIATOR_DIR/file1"
		MINIMUM_SPACE=1024 REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --verbose
		assertEquals "Run without warnings and with a deletion with parameters [$i]." "0" $?
	done

	if [ "$LOCAL_OS" != "msys" ] && [ "$LOCAL_OS" != "Cygwin" ]; then
		# Resuming a lock of another instance is a warning that only exists on the remote side
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "FORCE_STRANGER_LOCK_RESUME" true
		for i in "${osyncParameters[$__quickRemote]}" "${osyncParameters[$__confRemote]}"; do
			for option in "" "--silent" "--errors-only"; do
				PrepareLocalDirs
				mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
				echo 65536@bogusinstance > "$TARGET_DIR/$OSYNC_WORKDIR/lock"
				FORCE_STRANGER_LOCK_RESUME=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i $option
				assertEquals "Remote warning must be reported with parameters [$i $option]." "2" $?
			done
		done
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "FORCE_STRANGER_LOCK_RESUME" false
	fi
}

function test_LateExclusions () {
	local dir
	local file
	local run

	# Files that get excluded after having been synchronized must be kept, whereas real deletions must still be propagated

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "RSYNC_EXCLUDE_PATTERN" ""
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "RSYNC_EXCLUDE_PATTERN" ""

		mkdir -p "$INITIATOR_DIR/late dir/sub"
		for file in "late.tmp" "late dir/sub/file" "deletedOnInitiator" "deletedOnTarget" "keep"; do
			echo "content" > "$INITIATOR_DIR/$file"
		done

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First run with parameters [$i]." "0" $?

		SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "RSYNC_EXCLUDE_PATTERN" '"*.tmp;late dir"'
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "RSYNC_EXCLUDE_PATTERN" '"*.tmp;late dir"'
		rm -f "$INITIATOR_DIR/deletedOnInitiator" "$TARGET_DIR/deletedOnTarget"

		# The second run must not consider the files as deleted either
		for run in 1 2; do
			RSYNC_EXCLUDE_PATTERN="*.tmp;late dir" REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "Run [$run] with new exclusions with parameters [$i]." "0" $?

			for dir in "$INITIATOR_DIR" "$TARGET_DIR"; do
				for file in "late.tmp" "late dir/sub/file" "keep"; do
					[ -f "$dir/$file" ]
					assertEquals "File [$dir/$file] must be kept on run [$run]" "0" $?
				done
				for file in "deletedOnInitiator" "deletedOnTarget"; do
					[ ! -e "$dir/$file" ]
					assertEquals "File [$dir/$file] must be deleted on run [$run]" "0" $?
				done
			done
		done
	done

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "RSYNC_EXCLUDE_PATTERN" "*.php"
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "RSYNC_EXCLUDE_PATTERN" "*.php"
}

function test_UnsafeFileNames () {
	local dir
	local file
	local count
	local files
	local kept

	# Names must neither be interpreted as patterns nor get altered. Every name has a similar one that must be kept
	files=("a " " a" "a -> b" "x[1]" "y*z" "q?" "#h" ";s" "!" "+ p" "- m" "b\\c" "w\\*" "-n" "a.c" "aXc/f" "f" "p(q/1" "p(q/2" "d \$(id)/\`x\`" "é'\"")
	kept=("a" "x1" "yz" "yyz" "qq" "h" "s" "p" "m" "bc" "w" "wx" "n" "sub/f" "keep")

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		for file in "${files[@]}" "${kept[@]}"; do
			mkdir -p "$(dirname -- "$INITIATOR_DIR/$file")"
			echo "content" > "$INITIATOR_DIR/$file"
		done
		echo "excluded" > "$INITIATOR_DIR/excluded.php"

		RSYNC_EXCLUDE_PATTERN="*.php" REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First run with parameters [$i]." "0" $?

		# Delete one file out of two on each replica, folder p(q completely on initiator
		count=0
		for file in "${files[@]}"; do
			count=$((count+1))
			if [ $((count%2)) -eq 0 ] || [ "$file" == "p(q/1" ]; then
				rm -f "$INITIATOR_DIR/$file"
			else
				rm -f "$TARGET_DIR/$file"
			fi
		done
		rm -rf "$INITIATOR_DIR/p(q" "$INITIATOR_DIR/aXc" "$TARGET_DIR/d \$(id)"
		# Must be updated although another file named f gets deleted
		sleep 1
		echo "updated" > "$INITIATOR_DIR/sub/f"

		RSYNC_EXCLUDE_PATTERN="*.php" REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Deletion run with parameters [$i]." "0" $?
		assertEquals "File [sub/f] must be updated" "updated" "$(cat "$TARGET_DIR/sub/f")"

		RSYNC_EXCLUDE_PATTERN="*.php" REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Third run with parameters [$i]." "0" $?

		for dir in "$INITIATOR_DIR" "$TARGET_DIR"; do
			for file in "${files[@]}"; do
				[ ! -e "$dir/$file" ]
				assertEquals "File [$dir/$file] must be deleted" "0" $?
			done
			for file in "${kept[@]}"; do
				[ -f "$dir/$file" ]
				assertEquals "File [$dir/$file] must be kept" "0" $?
			done
		done
		[ ! -e "$TARGET_DIR/excluded.php" ]
		assertEquals "Excluded file must not be synchronized" "0" $?

		# Line breaks are not supported, the user must be told
		file="line"$'\n'"break"
		echo "content" > "$INITIATOR_DIR/$file"
		RSYNC_EXCLUDE_PATTERN="*.php" REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Run with line break in name with parameters [$i]." "0" $?
		rm -f "$INITIATOR_DIR/$file"
		RSYNC_EXCLUDE_PATTERN="*.php" REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Deletion of file with line break must be reported as warning with parameters [$i]." "2" $?
	done
}

function test_NewFilesInDeletedDirs () {
	local pair
	local from
	local to
	local dir
	local file
	local softDelete

	# Files created in a directory which gets deleted on the other replica must be kept, the ones already synchronized must be deleted
	for i in "${osyncParameters[@]}"; do
		for softDelete in true false; do
			for pair in "$INITIATOR_DIR $TARGET_DIR" "$TARGET_DIR $INITIATOR_DIR"; do
				read -r from to <<< "$pair"
				cd "$OSYNC_DIR"
				PrepareLocalDirs
				# a-b and "a b" are sorted between a and a/...
				for file in "a/old" "a/sub/old" "a/gone/old" "a/x[1]/old" "a-b/old" "a b/old" "ab/old" "keep"; do
					mkdir -p "$(dirname "$INITIATOR_DIR/$file")"
					echo "content of $file" > "$INITIATOR_DIR/$file"
				done

				SOFT_DELETE=$softDelete REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
				assertEquals "First run with SOFT_DELETE=$softDelete and parameters [$i]." "0" $?

				rm -rf "$from/a" "$from/a-b" "$from/a b"
				mkdir -p "$to/a/newdir/deep" "$to/a/emptydir"
				for file in "a/new" "a/sub/new" "a/x[1]/new" "a/newdir/deep/new"; do
					echo "new" > "$to/$file"
				done

				SOFT_DELETE=$softDelete REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
				assertEquals "Deletion run with SOFT_DELETE=$softDelete and parameters [$i]." "0" $?
				SOFT_DELETE=$softDelete REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
				assertEquals "Third run with SOFT_DELETE=$softDelete and parameters [$i]." "0" $?

				for dir in "$INITIATOR_DIR" "$TARGET_DIR"; do
					for file in "a/new" "a/sub/new" "a/x[1]/new" "a/newdir/deep/new" "ab/old" "keep"; do
						[ -f "$dir/$file" ]
						assertEquals "File [$dir/$file] must exist" "0" $?
					done
					[ -d "$dir/a/emptydir" ]
					assertEquals "Directory [$dir/a/emptydir] must exist" "0" $?
					for file in "a/old" "a/sub/old" "a/gone" "a/x[1]/old" "a-b" "a b"; do
						[ ! -e "$dir/$file" ]
						assertEquals "File [$dir/$file] must be deleted" "0" $?
					done
				done

				if [ $softDelete == true ]; then
					for file in "a/old" "a/sub/old" "a/gone/old" "a/x[1]/old" "a-b/old" "a b/old"; do
						assertEquals "File [$file] must be kept in soft deletion dir" "content of $file" "$(cat "$to/$OSYNC_DELETE_DIR/$file")"
					done
				fi
			done
		done

		# Backups must be complete when directories with similar names get deleted
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		mkdir -p "$INITIATOR_DIR/a/sub" "$INITIATOR_DIR/a-b"
		echo "content" | tee "$INITIATOR_DIR/a/f" "$INITIATOR_DIR/a/sub/f" "$INITIATOR_DIR/a-b/f" > /dev/null
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First run with parameters [$i]." "0" $?
		rm -rf "$INITIATOR_DIR/a" "$INITIATOR_DIR/a-b"
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Deletion run with parameters [$i]." "0" $?
		[ ! -e "$TARGET_DIR/a" ] && [ ! -e "$TARGET_DIR/a-b" ]
		assertEquals "Directories must be deleted" "0" $?
		[ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/a/f" ] && [ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/a/sub/f" ] && [ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/a-b/f" ]
		assertEquals "All deleted files must be kept in soft deletion dir" "0" $?
	done
}

function test_SoftDeleteDefault () {
	local conf="$CONF_DIR/tmp.softdelete.conf"

	# SOFT_DELETE must be enabled when it is not configured
	grep -v "^SOFT_DELETE=" "$CONF_DIR/$LOCAL_CONF" > "$conf"

	for i in "${osyncParameters[$__quickLocal]}" "$conf --non-interactive"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		echo "content" > "$INITIATOR_DIR/file"
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First run without SOFT_DELETE with parameters [$i]." "0" $?
		rm -f "$INITIATOR_DIR/file"
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Deletion run without SOFT_DELETE with parameters [$i]." "0" $?
		[ ! -e "$TARGET_DIR/file" ] && [ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/file" ]
		assertEquals "Deleted file must be in soft deletion dir" "0" $?
	done
	rm -f "$conf"
}

function test_EqualSignInArguments () {
	local initiator="$OSYNC_TESTS_DIR/first=dir/a=I"
	local target="$OSYNC_TESTS_DIR/second=dir/a=T"
	local targets=("$target")

	if [ "${osyncParameters[$__quickRemote]}" != "" ]; then
		targets+=("ssh://localhost:$SSH_PORT/$target")
	fi

	for i in "${targets[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		mkdir -p "$initiator" "$target"
		echo "content" > "$initiator/fromInitiator"
		echo "content" > "$target/fromTarget"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE --initiator="$initiator" --target="$i" --rsakey="${homedir}/.ssh/${PRIVKEY_NAME}" --remote-token=SomeAlphaNumericToken9 --instance-id="id=1" --non-interactive
		assertEquals "Run with equal signs in arguments for target [$i]." "0" $?
		[ -f "$target/fromInitiator" ] && [ -f "$initiator/fromTarget" ]
		assertEquals "Files must be synchronized" "0" $?

		rm -f "$initiator/fromInitiator"
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE --initiator="$initiator" --target="$i" --rsakey="${homedir}/.ssh/${PRIVKEY_NAME}" --remote-token=SomeAlphaNumericToken9 --instance-id="id=1" --non-interactive
		assertEquals "Deletion run with equal signs in arguments for target [$i]." "0" $?
		[ ! -e "$target/fromInitiator" ] && [ -f "$initiator/fromTarget" ]
		assertEquals "File must be deleted" "0" $?
		[ -f "$initiator/$OSYNC_STATE_DIR/initiator-tree-after-id=1" ]
		assertEquals "State files must contain the whole instance id" "0" $?
	done
}

function test_DaemonArguments () {
	local initiator="$OSYNC_TESTS_DIR/initiator dir"
	local target="$OSYNC_TESTS_DIR/target dir"
	local execDir="$OSYNC_TESTS_DIR/exec dir"
	local targets=("$target")
	local arguments
	local pid
	local count

	if ! type inotifywait > /dev/null 2>&1; then
		echo "Skipping daemon arguments test without inotifywait."
		return 0
	fi

	if [ "${osyncParameters[$__quickRemote]}" != "" ]; then
		targets+=("ssh://localhost:$SSH_PORT/$target")
	fi

	# Runs launched by daemon mode must use the same arguments, including state directories and token
	for i in "${targets[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		mkdir -p "$initiator" "$target" "$execDir" "$OSYNC_TESTS_DIR/initiator state" "$OSYNC_TESTS_DIR/target state"
		cp "$OSYNC_EXECUTABLE" "$execDir/osync.sh"
		echo "content" > "$initiator/deleted"
		echo "content" > "$initiator/kept"

		arguments=(--initiator="$initiator" --target="$i" --rsakey="${homedir}/.ssh/${PRIVKEY_NAME}" --remote-token=SomeAlphaNumericToken9 --instance-id=daemonargs --initiator-state-dir="$OSYNC_TESTS_DIR/initiator state" --target-state-dir="$OSYNC_TESTS_DIR/target state" --non-interactive)

		REMOTE_HOST_PING=$RHOST_PING "$execDir/osync.sh" "${arguments[@]}"
		assertEquals "First run for target [$i]." "0" $?

		rm -f "$initiator/deleted"
		echo "content" > "$initiator/new"

		REMOTE_HOST_PING=$RHOST_PING MIN_WAIT=1 "$execDir/osync.sh" "${arguments[@]}" --on-changes &
		pid=$!
		count=0
		while ([ ! -f "$target/new" ] || [ -e "$target/deleted" ]) && [ $count -lt 60 ]; do
			sleep 1
			count=$((count+1))
		done
		kill $pid
		wait $pid 2> /dev/null

		[ -f "$target/new" ]
		assertEquals "Daemon must synchronize new files for target [$i]" "0" $?
		[ ! -e "$target/deleted" ] && [ ! -e "$initiator/deleted" ]
		assertEquals "Daemon must know about deletions since last normal run for target [$i]" "0" $?
		[ ! -e "$initiator/$OSYNC_STATE_DIR/initiator-tree-after-daemonargs" ]
		assertEquals "Daemon must not use default state directory for target [$i]" "0" $?
	done
}

function test_SshFilter () {
	local filter="$OSYNC_DIR/ssh_filter.sh"
	local fakeHome="$OSYNC_TESTS_DIR/home"

	cd "$OSYNC_DIR"
	PrepareLocalDirs
	mkdir -p "$fakeHome/.ssh"

	assertEquals "Right token must be accepted" "RUN" "$(HOME="$fakeHome" SSH_ORIGINAL_COMMAND="env _REMOTE_TOKEN=Token9 echo RUN" bash "$filter" Token9)"
	assertNotEquals "Longer token must be refused" "RUN" "$(HOME="$fakeHome" SSH_ORIGINAL_COMMAND="env _REMOTE_TOKEN=Token99 echo RUN" bash "$filter" Token9)"
	assertNotEquals "Wrong token must be refused" "RUN" "$(HOME="$fakeHome" SSH_ORIGINAL_COMMAND="env _REMOTE_TOKEN=Other echo RUN" bash "$filter" Token9)"
	assertNotEquals "Command without token must be refused" "RUN" "$(HOME="$fakeHome" SSH_ORIGINAL_COMMAND="echo RUN" bash "$filter" Token9)"
	grep "No token configured" "$fakeHome/.ssh/ssh_filter.log" > /dev/null
	assertNotEquals "Configured token must not log a warning" "0" $?

	# Without configured token, any token is accepted but this gets logged once
	assertEquals "Any token must be accepted when none is configured" "RUN" "$(HOME="$fakeHome" SSH_ORIGINAL_COMMAND="env _REMOTE_TOKEN=Token9 echo RUN" bash "$filter")"
	assertEquals "Any token must be accepted when none is configured" "RUN" "$(HOME="$fakeHome" SSH_ORIGINAL_COMMAND="env _REMOTE_TOKEN=Other echo RUN" bash "$filter")"
	assertNotEquals "Command without token must be refused when none is configured" "RUN" "$(HOME="$fakeHome" SSH_ORIGINAL_COMMAND="echo RUN" bash "$filter")"
	assertEquals "Missing token must be logged once" "1" "$(grep -c "No token configured" "$fakeHome/.ssh/ssh_filter.log")"
}

function test_SpecialCharactersInPaths () {
	local names
	local name
	local baseDir="$OSYNC_TESTS_DIR/special"
	local initiator
	local target
	local targets
	local arguments
	local options
	local pid
	local count

	# Replica and state paths must be used as they are. 'a/Ia' and 'a/Ta' exist so using a truncated path is noticed instead of failing
	names=('a$b' 'a`id`$(id)${b}' "a \"q\" it's" 'a\b\$c' 'a  [1]*?;#&!(')

	for name in "${names[@]}"; do
		initiator="$baseDir/$name/I$name"
		target="$baseDir/$name/T$name"
		targets=("$target")
		if [ "${osyncParameters[$__quickRemote]}" != "" ]; then
			targets+=("ssh://localhost:$SSH_PORT/$target")
		fi

		for i in "${targets[@]}"; do
			# Default state directories, then custom ones with conflict detection
			for options in default custom; do
				cd "$OSYNC_DIR"
				PrepareLocalDirs
				mkdir -p "$initiator/dir" "$target" "$baseDir/a/Ia" "$baseDir/a/Ta"
				echo "wrong" > "$baseDir/a/Ia/wrongInitiator"
				echo "wrong" > "$baseDir/a/Ta/wrongTarget"
				echo "content" | tee "$initiator/dir/fromInitiator" "$initiator/kept" > "$target/fromTarget"

				arguments=(--initiator="$initiator" --target="$i" --rsakey="${homedir}/.ssh/${PRIVKEY_NAME}" --remote-token=SomeAlphaNumericToken9 --instance-id=special --non-interactive)
				if [ $options == custom ]; then
					mkdir -p "$baseDir/$name/state I$name" "$baseDir/$name/state T$name"
					arguments+=(--initiator-state-dir="$baseDir/$name/state I$name" --target-state-dir="$baseDir/$name/state T$name" --log-conflicts)
				fi

				PRESERVE_ACL=true PRESERVE_XATTR=false REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE "${arguments[@]}"
				assertEquals "First run with $options state directories for target [$i]." "0" $?
				[ -f "$target/dir/fromInitiator" ] && [ -f "$initiator/fromTarget" ]
				assertEquals "Files must be synchronized for target [$i]" "0" $?

				rm -rf "$initiator/dir" "$target/fromTarget"
				PRESERVE_ACL=true PRESERVE_XATTR=false REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE "${arguments[@]}"
				assertEquals "Deletion run with $options state directories for target [$i]." "0" $?
				[ ! -e "$target/dir" ] && [ ! -e "$initiator/fromTarget" ]
				assertEquals "Files must be deleted for target [$i]" "0" $?
				[ -f "$target/$OSYNC_DELETE_DIR/dir/fromInitiator" ] && [ -f "$initiator/$OSYNC_DELETE_DIR/fromTarget" ]
				assertEquals "Files must be in soft deletion dir for target [$i]" "0" $?
				[ -f "$initiator/kept" ] && [ -f "$target/kept" ]
				assertEquals "Other files must be kept for target [$i]" "0" $?

				# Nothing may be read from or written to other directories
				assertEquals "Other directories must not be changed for target [$i]" "2" "$(find "$baseDir/a/Ia" "$baseDir/a/Ta" -type f | wc -l | tr -d ' ')"
				[ "$(find "$initiator" "$target" -name "wrong*" | wc -l | tr -d ' ')" -eq 0 ]
				assertEquals "Other directories must not be synchronized for target [$i]" "0" $?
			done
		done
	done

	# Daemon mode must watch the right directory
	if ! type inotifywait > /dev/null 2>&1; then
		return 0
	fi
	cd "$OSYNC_DIR"
	PrepareLocalDirs
	initiator="$baseDir/a\$b"
	mkdir -p "$initiator" "$baseDir/a"
	REMOTE_HOST_PING=$RHOST_PING MIN_WAIT=1 $OSYNC_EXECUTABLE --initiator="$initiator" --target="$TARGET_DIR" --instance-id=special --non-interactive --on-changes &
	pid=$!
	count=0
	while [ ! -d "$TARGET_DIR/$OSYNC_WORKDIR" ] && [ $count -lt 30 ]; do
		sleep 1
		count=$((count+1))
	done
	# Let the first sync finish before changing something
	sleep 5
	echo "content" > "$initiator/new"
	count=0
	while [ ! -f "$TARGET_DIR/new" ] && [ $count -lt 30 ]; do
		sleep 1
		count=$((count+1))
	done
	kill $pid
	wait $pid 2> /dev/null
	[ -f "$TARGET_DIR/new" ]
	assertEquals "Daemon must notice changes in [$initiator]" "0" $?
}

function test_SpecialCharactersInExclusions () {
	local conf="$CONF_DIR/tmp.exclusions.conf"
	local pattern
	local file

	# Patterns may contain dollar signs, whether they are escaped or not
	for pattern in '$RECYCLE.BIN;b`id`;*.$$$;c"d;*.php' '\$RECYCLE.BIN;b\`id\`;*.\$\$\$;c\"d;*.php'; do
		grep -v "^RSYNC_EXCLUDE_PATTERN=" "$CONF_DIR/$LOCAL_CONF" > "$conf"
		echo "RSYNC_EXCLUDE_PATTERN='$pattern'" >> "$conf"

		for i in "${osyncParameters[$__quickLocal]}" "${osyncParameters[$__quickRemote]}" "$conf --non-interactive"; do
			if [ "$i" == "" ]; then
				continue
			fi
			cd "$OSYNC_DIR"
			PrepareLocalDirs
			mkdir "$INITIATOR_DIR/\$RECYCLE.BIN"
			for file in '$RECYCLE.BIN/file' 'b`id`' 'temp.$$$' 'c"d' 'file.php' '.BIN' 'temp' 'b' 'kept'; do
				echo "content" > "$INITIATOR_DIR/$file"
			done

			RSYNC_EXCLUDE_PATTERN="$pattern" REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "Run with exclusions [$pattern] and parameters [$i]." "0" $?
			for file in '$RECYCLE.BIN' 'b`id`' 'temp.$$$' 'c"d' 'file.php'; do
				[ ! -e "$TARGET_DIR/$file" ]
				assertEquals "File [$file] must be excluded by [$pattern]" "0" $?
			done
			for file in '.BIN' 'temp' 'b' 'kept'; do
				[ -f "$TARGET_DIR/$file" ]
				assertEquals "File [$file] must be synchronized with exclusions [$pattern]" "0" $?
			done
		done
	done
	rm -f "$conf"
}

function test_TargetHelperExample () {
	local conf="$CONF_DIR/tmp.target-helper.conf"
	local pid
	local count=0

	if ! type inotifywait > /dev/null 2>&1; then
		echo "Skipping target helper test without inotifywait."
		return 0
	fi

	# The example config file must contain everything that is needed to start
	cd "$OSYNC_DIR"
	PrepareLocalDirs
	cp "$OSYNC_DIR/target-helper.conf.example" "$conf"
	SetConfFileValue "$conf" "INITIATOR_SYNC_DIR" "\"$INITIATOR_DIR\""
	SetConfFileValue "$conf" "TARGET_SYNC_DIR" "\"$TARGET_DIR\""

	$OSYNC_EXECUTABLE "$conf" --on-changes-target &
	pid=$!
	while [ ! -f "$INITIATOR_DIR/.osync-update.push" ] && [ $count -lt 15 ]; do
		sleep 1
		count=$((count+1))
	done
	kill $pid 2> /dev/null
	wait $pid 2> /dev/null

	[ -f "$INITIATOR_DIR/.osync-update.push" ]
	assertEquals "Target helper must notify initiator" "0" $?
	rm -f "$conf"
}

function test_FileMove () {
	local os
	local dir="$OSYNC_TESTS_DIR/move"

	# FileMove copies and deletes on macOS, and must have the same results as mv
	for os in "$LOCAL_OS" "MacOSX"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs
		mkdir -p "$dir/a dir/sub/empty" "$dir/deleted/other"
		echo "content" | tee "$dir/a dir/file" "$dir/a dir/sub/file" "$dir/file" "$dir/readonly" "$dir/list" > /dev/null
		echo "earlier" | tee "$dir/deleted/other/file" "$dir/existing list" > /dev/null
		ln -s "file" "$dir/a dir/link"
		ln -s "sub" "$dir/a dir/dirlink"
		ln -s "a dir" "$dir/linktodir"
		chmod 750 "$dir/a dir/sub"
		chmod 444 "$dir/readonly"

		for i in "a dir" "file" "readonly" "linktodir"; do
			(LOCAL_OS="$os"; FileMove "$dir/$i" "$dir/deleted")
			assertEquals "Move [$i] into a directory on [$os]" "0" $?
			[ ! -e "$dir/$i" ] && [ ! -L "$dir/$i" ]
			assertEquals "Source [$i] must be removed on [$os]" "0" $?
		done
		(LOCAL_OS="$os"; FileMove "$dir/list" "$dir/existing list")
		assertEquals "Replace a file on [$os]" "0" $?
		assertEquals "File must be replaced on [$os]" "content" "$(cat "$dir/existing list")"

		assertEquals "Files that were already in the directory must be kept on [$os]" "earlier" "$(cat "$dir/deleted/other/file")"
		[ -f "$dir/deleted/a dir/file" ] && [ -f "$dir/deleted/a dir/sub/file" ] && [ -d "$dir/deleted/a dir/sub/empty" ] && [ -f "$dir/deleted/file" ] && [ -f "$dir/deleted/readonly" ]
		assertEquals "Everything must be moved on [$os]" "0" $?
		[ -L "$dir/deleted/a dir/link" ] && [ -L "$dir/deleted/a dir/dirlink" ] && [ -L "$dir/deleted/linktodir" ]
		assertEquals "Symlinks must not be replaced by the files they point to on [$os]" "0" $?
		[ "$(ls -ld "$dir/deleted/a dir/sub" | cut -c1-10)" == "drwxr-x---" ]
		assertEquals "Permissions must be kept on [$os]" "0" $?

		(LOCAL_OS="$os"; FileMove "$dir/missing" "$dir/deleted" 2> /dev/null)
		assertNotEquals "Moving a missing file must fail on [$os]" "0" $?
	done
}

function test_softdeletion_cleanup () {
	#declare -A files

	files=()
	files[0]="$INITIATOR_DIR/$OSYNC_DELETE_DIR/someDeletedFileInitiator"
	files[1]="$TARGET_DIR/$OSYNC_DELETE_DIR/someDeletedFileTarget"
	files[2]="$INITIATOR_DIR/$OSYNC_BACKUP_DIR/someBackedUpFileInitiator"
	files[3]="$TARGET_DIR/$OSYNC_BACKUP_DIR/someBackedUpFileTarget"

	DirA="$INITIATOR_DIR/$OSYNC_DELETE_DIR/somedir"
	DirB="$TARGET_DIR/$OSYNC_DELETE_DIR/someotherdir"

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs

		# First run
		#REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		#assertEquals "First deletion run with parameters [$i]." "0" $?

		# Get current drive
		drive=$(df "$OSYNC_DIR" | tail -1 | awk '{print $1}')

		# Create some deleted & backed up files, some new and some old
		for file in "${files[@]}"; do
			# Create directories first if they do not exist (deletion dir is created by osync, backup dir is created by rsync only when needed)
			if [ ! -d "$(dirname $file)" ]; then
				mkdir -p "$(dirname $file)"
			fi

			touch "$file.new"

			if [ "$RUNNING_ON_GITHUB_ACTIONS" == true ] || [ "$LOCAL_OS" == "BSD" ] || [ "$LOCAL_OS" == "MacOSX" ] || [ "$LOCAL_OS" == "WinNT10" ] || [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
				echo "Skipping changing ctime on file because travis / bsd / macos / Win10 / msys / cygwin does not support debugfs"
			else
				CreateOldFile "$file.old"
			fi
		done
		if [ "$RUNNING_ON_GITHUB_ACTIONS" == true ] || [ "$LOCAL_OS" == "BSD" ] || [ "$LOCAL_OS" == "MacOSX" ] || [ "$LOCAL_OS" == "WinNT10" ] || [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
			echo "Skipping changing ctime on dir too"
		else
			CreateOldFile "$DirA" true
			CreateOldFile "$DirB" true
		fi

		# Second run
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i

		# Check file presence
		for file in "${files[@]}"; do
			[ -f "$file.new" ]
			assertEquals "New softdeleted / backed up file [$file.new] exists." "0" $?

			if [ "$RUNNING_ON_GITHUB_ACTIONS" == true ] || [ "$LOCAL_OS" == "BSD" ] || [ "$LOCAL_OS" == "MacOSX" ] || [ "$LOCAL_OS" == "WinNT10" ] || [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
				[ ! -f "$file.old" ]
				assertEquals "Old softdeleted / backed up file [$file.old] is deleted permanently." "0" $?
			else
				[ ! -f "$file.old" ]
				assertEquals "Old softdeleted / backed up file [$file.old] is deleted permanently." "1" $?
			fi
		done

		if [ "$RUNNING_ON_GITHUB_ACTIONS" == true ] || [ "$LOCAL_OS" == "BSD" ] || [ "$LOCAL_OS" == "MacOSX" ] || [ "$LOCAL_OS" == "WinNT10" ] || [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
			[ ! -d "$DirA" ]
			assertEquals "Old softdeleted / backed up directory [$dirA] is deleted permanently." "0" $?
			[ ! -d "$DirB" ]
			assertEquals "Old softdeleted / backed up directory [$dirB] is deleted permanently." "0" $?
		else
			[ ! -d "$DirA" ]
			assertEquals "Old softdeleted / backed up directory [$DirA] is deleted permanently." "1" $?
			[ ! -d "$DirB" ]
			assertEquals "Old softdeleted / backed up directory [$DirB] is deleted permanently." "1" $?
		fi
	done

}

function test_FileAttributePropagation () {

	if [ "$RUNNING_ON_GITHUB_ACTIONS" == true ]; then
		echo "Skipping FileAttributePropagation tests as travis does not support getfacl / setfacl."
		return 0
	fi

	if [ "$LOCAL_OS" == "MacOSX" ] || [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
		echo "Skipping FileAttributePropagation tests because [$LOCAL_OS]  does not support ACL."
		return 0
	fi

        SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "PRESERVE_ACL" true
        SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "PRESERVE_XATTR" true
        SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "PRESERVE_ACL" true
        SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "PRESERVE_XATTR" true

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs

		DirA="dir a"
		DirB="dir b"
		DirC="dir c"
		DirD="dir d"

		mkdir "$INITIATOR_DIR/$DirA"
		mkdir "$TARGET_DIR/$DirB"
		mkdir "$INITIATOR_DIR/$DirC"
		mkdir "$TARGET_DIR/$DirD"

		FileA="$DirA/FileA"
		FileB="$DirB/FileB"

		touch "$INITIATOR_DIR/$FileA"
		touch "$TARGET_DIR/$FileB"

		# First run
		PRESERVE_ACL=yes PRESERVE_XATTR=yes REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First deletion run with parameters [$i]." "0" $?

		sleep 1

		getfacl "$INITIATOR_DIR/$FileA" | grep "other::r--" > /dev/null
		assertEquals "Check getting ACL on initiator." "0" $?

		getfacl "$TARGET_DIR/$FileB" | grep "other::r--" > /dev/null
		assertEquals "Check getting ACL on target." "0" $?

		getfacl "$INITIATOR_DIR/$DirC" | grep "other::r-x" > /dev/null
		assertEquals "Check getting ACL on initiator subdirectory." "0" $?

		getfacl "$TARGET_DIR/$DirD" | grep "other::r-x" > /dev/null
		assertEquals "Check getting ACL on target subdirectory." "0" $?

		setfacl -m o::r-x "$INITIATOR_DIR/$FileA"
		assertEquals "Set ACL on initiator" "0" $?
		setfacl -m o::-w- "$TARGET_DIR/$FileB"
		assertEquals "Set ACL on target" "0" $?

		setfacl -m o::rwx "$INITIATOR_DIR/$DirC"
		assertEquals "Set ACL on initiator directory" "0" $?
		setfacl -m o::-wx "$TARGET_DIR/$DirD"
		assertEquals "Set ACL on target directory" "0" $?

		# Second run
		PRESERVE_ACL=yes PRESERVE_XATTR=yes REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First deletion run with parameters [$i]." "0" $?

		getfacl "$TARGET_DIR/$FileA" | grep "other::r-x" > /dev/null
		assertEquals "ACLs matched original value on target." "0" $?

		getfacl "$INITIATOR_DIR/$FileB" | grep "other::-w-" > /dev/null
		assertEquals "ACLs matched original value on initiator." "0" $?

		getfacl "$TARGET_DIR/$DirC" | grep "other::rwx" > /dev/null
		assertEquals "ACLs matched original value on target subdirectory." "0" $?

		getfacl "$INITIATOR_DIR/$DirD" | grep "other::-wx" > /dev/null
		assertEquals "ACLs matched original value on initiator subdirectory." "0" $?
	done

        SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "PRESERVE_ACL" false
        SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "PRESERVE_XATTR" false
        SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "PRESERVE_ACL" false
        SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "PRESERVE_XATTR" false
}

function test_ConflictBackups () {
	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs

		DirA="some dir"
		DirB="some other dir"

		mkdir -p "$INITIATOR_DIR/$DirA"
		mkdir -p "$TARGET_DIR/$DirB"

		FileA="$DirA/FileA"
		FileB="$DirB/File B"

		echo "$FileA" > "$INITIATOR_DIR/$FileA"
		echo "$FileB" > "$TARGET_DIR/$FileB"

		# First run
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First deletion run with parameters [$i]." "0" $?

		echo "$FileA+" > "$TARGET_DIR/$FileA"
		echo "$FileB+" > "$INITIATOR_DIR/$FileB"

		# Second run
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First deletion run with parameters [$i]." "0" $?

		[ -f "$INITIATOR_DIR/$OSYNC_BACKUP_DIR/$FileA" ]
		assertEquals "Backup file is present in [$INITIATOR_DIR/$OSYNC_BACKUP_DIR/$FileA]." "0" $?

		[ -f "$TARGET_DIR/$OSYNC_BACKUP_DIR/$FileB" ]
		assertEquals "Backup file is present in [$TARGET_DIR/$OSYNC_BACKUP_DIR/$FileB]." "0" $?
	done
}

function test_MultipleConflictBackups () {

	local additionalParameters

	# modify config files
	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "CONFLICT_BACKUP_MULTIPLE" true
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "CONFLICT_BACKUP_MULTIPLE" true

	if [ "$OSYNC_MIN_VERSION" != "1" ]; then
		additionalParameters="--errors-only --summary --no-prefix"
	fi

	for i in "${osyncParameters[@]}"; do

		echo "Running with parameters [$i]."

		cd "$OSYNC_DIR"
		PrepareLocalDirs

		FileA="FileA"
		FileB="FileB"

		echo "$FileA" > "$INITIATOR_DIR/$FileA"
		echo "$FileB" > "$TARGET_DIR/$FileB"

		# First run
		CONFLICT_BACKUP_MULTIPLE=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i $additionalParameters
		assertEquals "First deletion run with parameters [$i]." "0" $?

		echo "$FileA+" > "$TARGET_DIR/$FileA"
		echo "$FileB+" > "$INITIATOR_DIR/$FileB"

		# Second run
		CONFLICT_BACKUP_MULTIPLE=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i $additionalParameters
		assertEquals "First deletion run with parameters [$i]." "0" $?

		echo "$FileA-" > "$TARGET_DIR/$FileA"
		echo "$FileB-" > "$INITIATOR_DIR/$FileB"

		# Third run
		CONFLICT_BACKUP_MULTIPLE=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i $additionalParameters
		assertEquals "First deletion run with parameters [$i]." "0" $?

		echo "$FileA*" > "$TARGET_DIR/$FileA"
		echo "$FileB*" > "$INITIATOR_DIR/$FileB"

		# Fouth run
		CONFLICT_BACKUP_MULTIPLE=true REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i $additionalParameters
		assertEquals "First deletion run with parameters [$i]." "0" $?

		# This test may fail only on 31th December at 23:59 :)
		[ $(find "$INITIATOR_DIR/$OSYNC_BACKUP_DIR/" -type f -name "FileA.$(date '+%Y')*" | wc -l) -eq 3 ]
		assertEquals "3 Backup files are present in [$INITIATOR_DIR/$OSYNC_BACKUP_DIR/]." "0" $?

		[ $(find "$TARGET_DIR/$OSYNC_BACKUP_DIR/" -type f -name "FileB.$(date '+%Y')*" | wc -l) -eq 3 ]
		assertEquals "3 Backup files are present in [$TARGET_DIR/$OSYNC_BACKUP_DIR/]." "0" $?
	done

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "CONFLICT_BACKUP_MULTIPLE" false
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "CONFLICT_BACKUP_MULTIPLE" false
}

function test_Locking () {
# local not running = resume
# remote same instance_id = resume
# remote different instance_id = stop
# remote dfiffent instance_id + FORCE_STRANGER_LOCK_RESUME = resume

	# Initiator lock present should always be resumed if pid does not run
	for i in "${osyncParameters[@]}"; do

		cd "$OSYNC_DIR"
		PrepareLocalDirs

		mkdir -p "$INITIATOR_DIR/$OSYNC_WORKDIR"
		echo 65536 > "$INITIATOR_DIR/$OSYNC_WORKDIR/lock"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Should be able to resume when initiator has lock without running pid." "0" $?

		echo $$ > "$INITIATOR_DIR/$OSYNC_WORKDIR/lock"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Should never be able to resume when initiator has lock with running pid." "1" $?
	done

	# Target lock present should be resumed if instance ID is the same as current one
	PrepareLocalDirs
	mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
	echo 65536@quicklocal > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

	REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__quickLocal]}
	assertEquals "Should be able to resume locked target with same instance_id in quickLocal mode." "0" $?

	PrepareLocalDirs
	mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
	echo 65536@local > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

	REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__confLocal]}
	assertEquals "Should be able to resume locked target with same instance_id in confLocal mode." "0" $?

	if [ "$LOCAL_OS" != "msys" ] && [ "$LOCAL_OS" != "Cygwin" ]; then
		PrepareLocalDirs
		mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
		echo 65536@quickremote > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__quickRemote]}
		assertEquals "Should be able to resume locked target with same instance_id in quickRemote mode." "0" $?

		PrepareLocalDirs
		mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
		echo 65536@remote > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__confRemote]}
		assertEquals "Should be able to resume locked target with same instance_id in confRemote mode." "0" $?
	fi

	# Remote Target lock present should not be resumed if instance ID is NOT the same as current one, local target lock is resumed
	PrepareLocalDirs
	mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
	echo 65536@bogusinstance > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

	REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__quickLocal]}
	assertEquals "Should be able to resume locked local target with bogus instance id in quickLocal mode." "0" $?

	PrepareLocalDirs
	mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
	echo 65536@bogusinstance > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

	REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__confLocal]}
	assertEquals "Should be able to resume locked local target with bogus instance_id in confLocal mode." "0" $?

	if [ "$LOCAL_OS" != "msys" ] && [ "$LOCAL_OS" != "Cygwin" ]; then
		PrepareLocalDirs
		mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
		echo 65536@bogusinstance > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__quickRemote]}
		assertEquals "Should not be able to resume remote locked target with bogus instance_id in quickRemote mode." "1" $?

		PrepareLocalDirs
		mkdir -p "$TARGET_DIR/$OSYNC_WORKDIR"
		echo 65536@bogusinstance > "$TARGET_DIR/$OSYNC_WORKDIR/lock"

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__confRemote]}
		assertEquals "Should not be able to resume remote locked target with bogus instance_id in confRemote mode." "1" $?
	fi

	# Target lock present should be resumed if instance ID is NOT the same as current one but FORCE_STRANGER_UNLOCK=yes

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "FORCE_STRANGER_LOCK_RESUME" true
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "FORCE_STRANGER_LOCK_RESUME" true

	for i in "${osyncParameters[@]}"; do

		cd "$OSYNC_DIR"
		PrepareLocalDirs

		mkdir -p "$INITIATOR_DIR/$OSYNC_WORKDIR"
		echo 65536@bogusinstance > "$INITIATOR_DIR/$OSYNC_WORKDIR/lock"

		FORCE_STRANGER_UNLOCK=yes REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Should be able to resume when target has lock with different instance id but FORCE_STRANGER_UNLOCK=yes." "0" $?
	done

	SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "FORCE_STRANGER_LOCK_RESUME" false
	SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "FORCE_STRANGER_LOCK_RESUME" false
}

function test_ConflictDetetion () {
	# Tests compatible with v1.4+

	if [ $OSYNC_MIN_VERSION -lt 4 ]; then
		echo "Skipping conflict detection test because osync min version is $OSYNC_MIN_VERSION (must be 4 at least)."
		return 0
	fi

	for i in "${osyncParameters[@]}"; do

		cd "$OSYNC_DIR"
		PrepareLocalDirs

		FileA="some file"
		FileB="some other file"

		touch "$INITIATOR_DIR/$FileA"
		touch "$TARGET_DIR/$FileB"
		touch "$INITIATOR_DIR/$FileB"
		touch "$TARGET_DIR/$FileA"

		# Initializing treeList
		REMOTE_HOST_PING=$RHOST_PING _PARANOIA_DEBUG=no $OSYNC_EXECUTABLE $i --initialize
		assertEquals "Initialization run with parameters [$i]." "0" $?

		# Conflict detection compares timestamps in seconds
		sleep 1.1

		# Now modifying files on both sides

		echo "A" > "$INITIATOR_DIR/$FileA"
		echo "B" > "$TARGET_DIR/$FileB"
		echo "BB" > "$INITIATOR_DIR/$FileB"
		echo "AA" > "$TARGET_DIR/$FileA"

		# Now run should return conflicts

		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i --log-conflicts > "$FAKEROOT/output2.log" 2>&1
		assertEquals "Second run that should detect conflicts with parameters [$i]." "0" $?

		cat "$FAKEROOT/output2.log"

		#WIP TODO change output.log from output2.log for debug reasons
		grep "$INITIATOR_DIR/$FileA << >> $TARGET_DIR/$FileA" "$FAKEROOT/output2.log" 
		assertEquals "FileA conflict detect with parameters [$i]." "0" $?

		grep "$INITIATOR_DIR/$FileB << >> $TARGET_DIR/$FileB" "$FAKEROOT/output2.log"
		assertEquals "FileB conflict detect with parameters [$i]." "0" $?

		#TODO: Missing test for conflict prevalance (once we have FORCE_CONFLICT_PREVALANCE
	done
	return 0
}

function test_WaitForTaskCompletion () {
	local pids

	# Tests compatible with v1.1 syntax

	# These tests aren't really effective because in any case, output from WaitFor functions is always 0, which was a bad behavior in v1.1

	if [ "$OSYNC_MIN_VERSION" == "1" ]; then
		echo "Using v1.1 WaitForTaskCompletion test"

		# Needed in order to get PROCESS_test_CMD value
		InitLocalOSSettings

		# Standard wait
		sleep 2 &
		pid=$!
		WaitForTaskCompletion $pid 0 0 ${FUNCNAME[0]}
		assertEquals "WaitForTaskCompletion v1.1 test 1" "0" $?

		# Standard wait with warning
		sleep 5 &
		WaitForTaskCompletion $! 3 0 ${FUNCNAME[0]}
		assertEquals "WaitForTaskCompletion v1.1 test 2" "0" $?

		# Pid is killed
		sleep 5 &
		WaitForTaskCompletion $! 0 2 ${FUNCNAME[0]}
		assertEquals "WaitForTaskCompletion v1.1 test 3" "1" $?

		# Standard wait
		sleep 2 &
		WaitForCompletion $! 0 0 ${FUNCNAME[0]}
		assertEquals "WaitForCompletion test 1" "0" $?

		# Standard wait with warning
		sleep 5 &
		WaitForCompletion $! 3 0 ${FUNCNAME[0]}
		assertEquals "WaitForCompletion test 2" "0" $?

		# Pid is killed
		sleep 5 &
		WaitForCompletion $! 0 2 ${FUNCNAME[0]}
		assertEquals "WaitForCompletion test 3" "1" $?

		return 0
	fi

	# Tests if wait for task completion works correctly with v1.2+

	# Standard wait
	sleep 1 &
	pids="$!"
	sleep 2 &
	pids="$pids;$!"
	WaitForTaskCompletion $pids 0 0 $SLEEP_TIME $KEEP_LOGGING true true false ${FUNCNAME[0]}
	assertEquals "WaitForTaskCompletion test 1" "0" $?

	# Standard wait with warning
	sleep 2 &
	pids="$!"
	sleep 5 &
	pids="$pids;$!"

	WaitForTaskCompletion $pids 3 0 $SLEEP_TIME $KEEP_LOGGING true true false ${FUNCNAME[0]}
	assertEquals "WaitForTaskCompletion test 2" "0" $?

	# Both pids are killed
	sleep 5 &
	pids="$!"
	sleep 5 &
	pids="$pids;$!"

	WaitForTaskCompletion $pids 0 2 $SLEEP_TIME $KEEP_LOGGING true true false ${FUNCNAME[0]}
	assertEquals "WaitForTaskCompletion test 3" "2" $?

	# One of two pids are killed
	sleep 2 &
	pids="$!"
	sleep 10 &
	pids="$pids;$!"

	WaitForTaskCompletion $pids 0 3 $SLEEP_TIME $KEEP_LOGGING true true false ${FUNCNAME[0]}
	assertEquals "WaitForTaskCompletion test 4" "1" $?

	# Count since script begin, the following should output two warnings and both pids should get killed
	sleep 20 &
	pids="$!"
	sleep 20 &
	pids="$pids;$!"

	WaitForTaskCompletion $pids 3 5 $SLEEP_TIME $KEEP_LOGGING false true false ${FUNCNAME[0]}
	assertEquals "WaitForTaskCompletion test 5" "2" $?
}

function test_ExecTasksProcessStates () {
	local pids
	local state
	local PROCESS_STATE_CMD	# Overrides the global command for this test only

	# Exit codes must never be lost, whatever process state ExecTasks sees when it checks a pid:
	# Z = finished but not yet collected by bash, D = waiting for disk, S = sleeping, empty = no state available
	for state in Z D S ""; do
		PROCESS_STATE_CMD="echo $state"

		(sleep 1; exit 3) &
		pids="$!"
		(sleep 1; exit 0) &
		pids="$pids;$!"
		ExecTasks "$pids" "${FUNCNAME[0]}" false 0 0 0 0 true .1 0
		assertEquals "One of two tasks failed with process state [$state]" "1" $?

		(sleep 1; exit 0) &
		ExecTasks "$!" "${FUNCNAME[0]}" false 0 0 0 0 true .1 0
		assertEquals "Task succeeded with process state [$state]" "0" $?
	done
}

function test_ParallelExec () {
	if [ "$OSYNC_MIN_VERSION" == "1" ]; then
		echo "Skipping ParallelExec test because osync v1.1 ofunctions don't have this function."
		return 0
	fi

	local cmd

	# Test if parallelExec works correctly in array mode

	cmd="sleep 2;sleep 2;sleep 2;sleep 2"
	ParallelExec 4 "$cmd"
	assertEquals "ParallelExec test 1" "0" $?

	cmd="sleep 2;du /none;sleep 2"
	ParallelExec 2 "$cmd"
	assertEquals "ParallelExec test 2" "1" $?

	cmd="sleep 4;du /none;sleep 3;du /none;sleep 2"
	ParallelExec 3 "$cmd"
	assertEquals "ParallelExec test 3" "2" $?

	# Test if parallelExec works correctly in file mode

	echo "sleep 2" > "$TMP_FILE"
	echo "sleep 2" >> "$TMP_FILE"
	echo "sleep 2" >> "$TMP_FILE"
	echo "sleep 2" >> "$TMP_FILE"
	ParallelExec 4 "$TMP_FILE" true
	assertEquals "ParallelExec test 4" "0" $?

	echo "sleep 2" > "$TMP_FILE"
	echo "du /nome" >> "$TMP_FILE"
	echo "sleep 2" >> "$TMP_FILE"
	ParallelExec 2 "$TMP_FILE" true
	assertEquals "ParallelExec test 5" "1" $?

	echo "sleep 4" > "$TMP_FILE"
	echo "du /none" >> "$TMP_FILE"
	echo "sleep 3" >> "$TMP_FILE"
	echo "du /none" >> "$TMP_FILE"
	echo "sleep 2" >> "$TMP_FILE"
	ParallelExec 3 "$TMP_FILE" true
	assertEquals "ParallelExec test 6" "2" $?

	#function ParallelExec $numberOfProcesses $commandsArg $readFromFile $softTime $HardTime $sleepTime $keepLogging $counting $Spinner $noError $callerName
	# Test if parallelExec works correctly in array mode with full  time control

	cmd="sleep 5;sleep 5;sleep 5;sleep 5;sleep 5"
	ParallelExec 4 "$cmd" false 1 0 .05 3600 true true false ${FUNCNAME[0]}
	assertEquals "ParallelExec full test 1" "0" $?

	cmd="sleep 2;du /none;sleep 2;sleep 2;sleep 4"
	ParallelExec 2 "$cmd" false 0 0 .1 2 true false false ${FUNCNAME[0]}
	assertEquals "ParallelExec full test 2" "1" $?

	cmd="sleep 4;du /none;sleep 3;du /none;sleep 2"
	ParallelExec 3 "$cmd" false 1 2 .05 7000 true true false ${FUNCNAME[0]}
	assertNotEquals "ParallelExec full test 3" "0" $?
}

function test_TimeLimits () {
	local conf
	local dir
	local run
	local stubborn="$OSYNC_TESTS_DIR/stubborn.sh"

	for i in "${osyncParameters[@]}"; do
		cd "$OSYNC_DIR"
		PrepareLocalDirs

		# A command that ignores SIGTERM must not survive its time limit
		printf '#!/usr/bin/env bash\ntrap "" TERM\ncount=0\nwhile [ $count -lt 60 ]; do sleep 1; count=$((count+1)); done\n' > "$stubborn"
		chmod +x "$stubborn"
		for conf in "$LOCAL_CONF" "$REMOTE_CONF"; do
			SetConfFileValue "$CONF_DIR/$conf" "LOCAL_RUN_BEFORE_CMD" "\"$stubborn\""
			SetConfFileValue "$CONF_DIR/$conf" "MAX_EXEC_TIME_PER_CMD_BEFORE" 2
		done
		LOCAL_RUN_BEFORE_CMD="$stubborn" MAX_EXEC_TIME_PER_CMD_BEFORE=2 REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "Command exceeding its time limit with parameters [$i]." "1" $?
		pgrep -f "$stubborn" > /dev/null 2>&1
		assertNotEquals "Command [$stubborn] must be stopped" "0" $?
		pkill -9 -f "$stubborn" > /dev/null 2>&1
		for conf in "$LOCAL_CONF" "$REMOTE_CONF"; do
			SetConfFileValue "$CONF_DIR/$conf" "LOCAL_RUN_BEFORE_CMD" '""'
			SetConfFileValue "$CONF_DIR/$conf" "MAX_EXEC_TIME_PER_CMD_BEFORE" 0
		done

		# Deletions interrupted by the time limit must be done on next run instead of being undone
		PrepareLocalDirs
		mkdir -p "$INITIATOR_DIR/dir"
		echo "1" > "$INITIATOR_DIR/dir/slow1"
		echo "1" > "$INITIATOR_DIR/dir/slow2"
		echo "1" > "$INITIATOR_DIR/keep"
		REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		assertEquals "First run with parameters [$i]." "0" $?
		rm -f "$TARGET_DIR/dir/slow1" "$TARGET_DIR/dir/slow2"

		for conf in "$LOCAL_CONF" "$REMOTE_CONF"; do
			SetConfFileValue "$CONF_DIR/$conf" "HARD_MAX_EXEC_TIME" 10
		done
		(
		function mv {
			if [[ "$*" == *"/dir/slow"* ]]; then
				sleep 30
			fi
			command mv "$@"
		}
		export -f mv
		HARD_MAX_EXEC_TIME=10 REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
		)
		assertEquals "Deletions exceeding the time limit with parameters [$i]." "1" $?
		[ -f "$INITIATOR_DIR/dir/slow1" ] && [ -f "$INITIATOR_DIR/dir/slow2" ]
		assertEquals "Deletions must have been interrupted" "0" $?
		for conf in "$LOCAL_CONF" "$REMOTE_CONF"; do
			SetConfFileValue "$CONF_DIR/$conf" "HARD_MAX_EXEC_TIME" 10600
		done

		for run in 1 2; do
			REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE $i
			assertEquals "Run [$run] after interrupted deletions with parameters [$i]." "0" $?
			for dir in "$INITIATOR_DIR" "$TARGET_DIR"; do
				[ ! -e "$dir/dir/slow1" ] && [ ! -e "$dir/dir/slow2" ] && [ -f "$dir/keep" ]
				assertEquals "Interrupted deletions must be done in [$dir] on run [$run]" "0" $?
			done
		done
	done
	rm -f "$stubborn"
}

function test_timedExecution () {
	local arguments

	# Clever usage of indexes and exit codes
	# osync exits with 0 when no problem detected
	# exits with 1 when error detected (triggered by reaching HARD_MAX_EXEC_TIME)
	# exits with 2 when warning only detected (triggered by reaching SOFT_MAX_EXEC_TIME)

	softTimes=()
	softTimes[0]=7200 	# original values (to be executed at last in order to leave config file in original state)
	hardTimes[0]=10600
	softTimes[1]=0
	hardTimes[1]=3
	softTimes[2]=2
	hardTimes[2]=10600

	for x in 2 1 0; do

		SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "SOFT_MAX_EXEC_TIME" ${softTimes[$x]}
		SetConfFileValue "$CONF_DIR/$LOCAL_CONF" "HARD_MAX_EXEC_TIME" ${hardTimes[$x]}
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "SOFT_MAX_EXEC_TIME" ${softTimes[$x]}
		SetConfFileValue "$CONF_DIR/$REMOTE_CONF" "HARD_MAX_EXEC_TIME" ${hardTimes[$x]}

		for i in "${osyncParameters[@]}"; do
			cd "$OSYNC_DIR"
			PrepareLocalDirs

			echo "Test with args [$i $arguments]."
			SLEEP_TIME=1 SOFT_MAX_EXEC_TIME=${softTimes[$x]} HARD_MAX_EXEC_TIME=${hardTimes[$x]} $OSYNC_EXECUTABLE $i
			retval=$?
			if [ "$OSYNC_MIN_VERSION" -gt 1 ]; then
				assertEquals "Timed Execution test with timed SOFT_MAX_EXEC_TIME=${softTimes[$x]} and HARD_MAX_EXEC_TIME=${hardTimes[$x]}." $x $retval
			else
				# osync v1.1 had different exit codes, 240 was warning, anything else than 0 was error
				if [ $x -eq 2 ]; then
					assertEquals "Timed Execution test with timed SOFT_MAX_EXEC_TIME=${softTimes[$x]} and HARD_MAX_EXEC_TIME=${hardTimes[$x]}." 240 $retval
				elif [ $x -eq 1 ]; then
					assertNotEquals "Timed Execution test with timed SOFT_MAX_EXEC_TIME=${softTimes[$x]} and HARD_MAX_EXEC_TIME=${hardTimes[$x]}." 0 $retval
				else
					assertEquals "Timed Execution test with timed SOFT_MAX_EXEC_TIME=${softTimes[$x]} and HARD_MAX_EXEC_TIME=${hardTimes[$x]}." 0 $retval
				fi
			fi
		done
	done
}

function test_UpgradeConfRun () {
	if [ "$OSYNC_MIN_VERSION" == "1" ]; then
		echo "Skipping Upgrade script test because no further dev will happen on this for v1.1"
		return 0
	fi

	# Basic return code tests. Need to go deep into file presence testing
	cd "$OSYNC_DIR"
	PrepareLocalDirs

	# Make a security copy of the old config file
	cp "$CONF_DIR/$OLD_CONF" "$CONF_DIR/$TMP_OLD_CONF"

	./$OSYNC_UPGRADE "$CONF_DIR/$TMP_OLD_CONF"
	assertEquals "Conf file upgrade" "0" $?

	# Update remote conf files with SSH port
	sed -i.tmp 's#ssh://.*@localhost:[0-9]*/${homedir}/osync-tests/target#ssh://'$REMOTE_USER'@localhost:'$SSH_PORT'/${homedir}/osync-tests/target#' "$CONF_DIR/$TMP_OLD_CONF"

	$OSYNC_EXECUTABLE "$CONF_DIR/$TMP_OLD_CONF"
	assertEquals "Upgraded conf file execution test" "0" $?

	rm -f "$CONF_DIR/$TMP_OLD_CONF"
	rm -f "$CONF_DIR/$TMP_OLD_CONF.save"
}

function test_DaemonMode () {
	if [ "$LOCAL_OS" == "WinNT10" ] || [ "$LOCAL_OS" == "msys" ] || [ "$LOCAL_OS" == "Cygwin" ]; then
		echo "Skipping daemon mode test as [$LOCAL_OS] does not have inotifywait support."
		return 0
	fi

	for i in "${osyncDaemonParameters[@]}"; do

		cd "$OSYNC_DIR"
		PrepareLocalDirs

		FileA="FileA"
		FileB="FileB"
		FileC="FileC"

		touch "$INITIATOR_DIR/$FileA"
		touch "$TARGET_DIR/$FileB"

		$OSYNC_EXECUTABLE "$CONF_DIR/$LOCAL_CONF" --on-changes &
		pid=$!

		#TODO: Lower that value when dispatecher is written
		# Trivial value of 2xMIN_WAIT from config files
		echo "Sleeping for 120s"
		sleep 120

		[ -f "$TARGET_DIR/$FileB" ]
		assertEquals "File [$TARGET_DIR/$FileB] should be synced." "0" $?
		[ -f "$INITIATOR_DIR/$FileA" ]
		assertEquals "File [$INITIATOR_DIR/$FileB] should be synced." "0" $?

		touch "$INITIATOR_DIR/$FileC"
		rm -f "$INITIATOR_DIR/$FileA"
		rm -f "$TARGET_DIR/$FileB"

		echo "Sleeping for 120s"
		sleep 120

		[ ! -f "$TARGET_DIR/$FileB" ]
		assertEquals "File [$TARGET_DIR/$FileB] should be deleted." "0" $?
		[ ! -f "$INITIATOR_DIR/$FileA" ]
		assertEquals "File [$INITIATOR_DIR/$FileA] should be deleted." "0" $?

		[ -f "$TARGET_DIR/$OSYNC_DELETE_DIR/$FileA" ]
		assertEquals "File [$TARGET_DIR/$OSYNC_DELETE_DIR/$FileA] should be in soft deletion dir." "0" $?
		[ -f "$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileB" ]
		assertEquals "File [$INITIATOR_DIR/$OSYNC_DELETE_DIR/$FileB] should be in soft deletion dir." "0" $?

		[ -f "$TARGET_DIR/$FileC" ]
		assertEquals "File [$TARGET_DIR/$FileC] should be synced." "0" $?

		kill $pid
	done

}

function test_NoRemoteAccessTest () {
	RemoveSSH

	cd "$OSYNC_DIR"
	PrepareLocalDirs

	REMOTE_HOST_PING=$RHOST_PING $OSYNC_EXECUTABLE ${osyncParameters[$__confLocal]}
	assertEquals "Basic local test without remote access." "0" $?
}

. "$TESTS_DIR/shunit2/shunit2"
