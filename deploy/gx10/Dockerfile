FROM nvidia/cuda:13.0.0-runtime-ubuntu24.04@sha256:95318efecfd68ab3d109da5277863257b06137c84f34a87f38de970d5cd035d3
RUN apt-get update && apt-get install -y --no-install-recommends python3 libgomp1 \
    && rm -rf /var/lib/apt/lists/*
COPY runtime/ /opt/whisper/
COPY guard.py /opt/vadic/guard.py
ENV LD_LIBRARY_PATH=/opt/whisper:${LD_LIBRARY_PATH} \
    CUDA_CACHE_PATH=/tmp/cuda-cache \
    PYTHONDONTWRITEBYTECODE=1
WORKDIR /tmp
ENTRYPOINT ["python3", "-u", "/opt/vadic/guard.py"]
