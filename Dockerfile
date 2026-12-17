FROM python:3.11-slim

WORKDIR /app

COPY relay/requirements.txt ./requirements.txt
RUN pip install --no-cache-dir -r requirements.txt

COPY relay/server.py ./server.py
COPY client/mirror.html ./mirror.html

ENV PORT=8080
EXPOSE 8080

CMD ["python3", "server.py"]
