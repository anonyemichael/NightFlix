@echo off
REM Start the React Frontend in the background
cd /d "c:\Users\atubt\OneDrive\Desktop\movie_bot\web\frontend"
start "" /b npm run dev

REM Start the FastAPI Backend in the background
cd /d "c:\Users\atubt\OneDrive\Desktop\movie_bot"
start "" /b py -m uvicorn web.backend.api:app --port 8000
