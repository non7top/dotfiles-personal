FROM python:3.12-slim
LABEL local.repo="non7top/dotfiles-personal" local.purpose="background removal" local.lifecycle="cache"
RUN pip install --no-cache-dir "rembg[cpu]==2.0.98" \
 && mkdir -m 1777 /models
ENV REMBG_HOME=/models HOME=/tmp
COPY remove_bg.py /app/remove_bg.py
ENTRYPOINT ["python", "/app/remove_bg.py"]
