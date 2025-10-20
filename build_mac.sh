IMAGE_NAME=$1
if [[ -z "$1" ]]; then
  IMAGE_NAME=$(basename "$PWD")
fi


cp Dockerfile.mac ../Dockerfile
cd ..
# Force building on linux/amd64 so the toolchain inside the image can install 64-bit libclang correctly
docker build --platform=linux/amd64 . -t ${IMAGE_NAME}

