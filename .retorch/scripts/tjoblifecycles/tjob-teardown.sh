#!/bin/bash
# Copyright (c) Software Engineering Research Group (GIIS), University of Oviedo.
# All intellectual property rights on this file belong to GIIS.
# The tjob-teardown.sh script provides all the necessary commands to tear-down each TJob's Resources after the
# test execution has ended. It stores the container logs of the current TJob, tear down the containers
# and execute the custom commands provided in the custom-tjob-teardown file.

set -e

if [ "$#" -ne 2 ]; then
    "$SCRIPTS_FOLDER/printLog.sh" "ERROR" "TJob-tear-down" "Usage: $0 <TJobName> <Stage>"
    exit 1
fi

# Execute the script to write timestamp
"$SCRIPTS_FOLDER/writetime.sh" "$2" "$1"
"$SCRIPTS_FOLDER/printLog.sh" "DEBUG" "$1-tear-down" "Starting the TJob tear-down"
# Store docker logs
"$SCRIPTS_FOLDER/storeContainerLogs.sh" "$1"

# START Custom tear-down commands: they run BEFORE the containers are removed (e.g. to collect coverage data)
"$SCRIPTS_FOLDER/printLog.sh" "DEBUG" "$1-tear-down" "Start executing custom commands"
# Coverage (JaCoCo) of the TJob. It runs BEFORE the containers are removed, so the agent of the running SUT can be dumped.
EXEC_PATH="$WORKSPACE/target/coverage/execfiles"
COVERAGE_PATH="$WORKSPACE/target/coverage"
JACOCO_ENABLED="${JACOCO_ENABLED:-true}"

# Change to SUT location
cd "$SUT_LOCATION"

# The coverage is best effort: it runs in a sub-shell so that a failure never stops the teardown (the containers must always be removed).
if [ "${JACOCO_ENABLED:-false}" = "true" ]; then
  (
    set -e
    mkdir -p "$EXEC_PATH"

    # Dump Jacoco coverage from the running container
    docker exec "full-teaching-$1" java -jar /org.jacoco.cli-0.8.13-nodeps.jar dump --address localhost --port 6300 --destfile /jacoco.exec

    # Copy the exec file to the workspace
    docker cp "full-teaching-$1:/jacoco.exec" "$EXEC_PATH/jacoco-$1.exec"

    # Copy app.jar and extract classes ONCE, shared by all the TJobs. The TJobs of a stage finish at about the same time,
    # so the extraction is guarded by an atomic lock (mkdir): the first TJob extracts, the others wait until it is done.
    mkdir -p "$COVERAGE_PATH"
    if [ ! -f "$COVERAGE_PATH/.extracted" ]; then
      if mkdir "$COVERAGE_PATH/.extracting" 2>/dev/null; then
        echo "Extracting app.jar in $COVERAGE_PATH..."
        docker cp "full-teaching-$1:/app.jar" "$COVERAGE_PATH/app.jar"
        cd "$COVERAGE_PATH"
        jar xf "$COVERAGE_PATH/app.jar"
        wget -q "https://repo1.maven.org/maven2/org/jacoco/org.jacoco.cli/0.8.13/org.jacoco.cli-0.8.13-nodeps.jar"
        rm -rf "$COVERAGE_PATH/classes"
        mv "$COVERAGE_PATH/WEB-INF/classes" "$COVERAGE_PATH/classes"
        touch "$COVERAGE_PATH/.extracted"
      else
        echo "Another TJob is extracting app.jar in $COVERAGE_PATH, waiting for it..."
        waited=0
        while [ ! -f "$COVERAGE_PATH/.extracted" ] && [ "$waited" -lt 120 ]; do
          sleep 2
          waited=$((waited + 2))
        done
      fi
    else
      echo "app.jar already extracted in $COVERAGE_PATH, skipping extraction."
    fi
  ) || echo "WARNING: the coverage of $1 could not be collected, continuing with the tear-down"
fi

"$SCRIPTS_FOLDER/printLog.sh" "DEBUG" "$1-tear-down" "End executing custom commands"
# END Custom tear-down commands

# Change to SUT location
cd "$SUT_LOCATION"

# Tear down Docker containers and volumes
"$SCRIPTS_FOLDER/printLog.sh" "DEBUG" "$1-tear-down" "Tearing down Docker containers and volumes for TJOB $1"
docker compose -f docker-compose.yml --env-file "$WORKSPACE/.retorch/envfiles/$1.env" --ansi never -p "$1" down --volumes

# Return to the original working directory
cd "$WORKSPACE"

"$SCRIPTS_FOLDER/printLog.sh" "DEBUG" "$1-tear-down" "Tear-down ended"
"$SCRIPTS_FOLDER/resourcemonitor.sh" stop "$1"
# Execute the script to write timestamp again
"$SCRIPTS_FOLDER/writetime.sh" "$2" "$1"
