FROM python:3.12-slim
WORKDIR /app
RUN pip install --no-cache-dir flask
COPY app.py index.html ./
EXPOSE 5001
CMD ["python3", "app.py"]
