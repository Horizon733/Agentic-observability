#!/usr/bin/env bash
# Delete the whole kind cluster (all data is lost).
source "$(dirname "$0")/lib.sh"
kind delete cluster --name campus
