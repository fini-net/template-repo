#!/usr/bin/env bash
# fixture stub, newer template_update.sh: reports the stdin it was left
read -r answer || answer="(end of input)"
echo "fixture: new copy read '$answer'"
