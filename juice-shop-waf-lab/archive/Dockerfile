FROM python:3.12-alpine
WORKDIR /app
COPY collector.py .
ENV PYTHONUNBUFFERED=1
EXPOSE 8088
CMD ["python", "/app/collector.py"]
