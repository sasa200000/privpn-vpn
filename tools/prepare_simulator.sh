set -euo pipefail
rm -rf simulator/lib/app simulator/assets
cp -r client/lib simulator/lib/app
cp -r client/assets simulator/assets
