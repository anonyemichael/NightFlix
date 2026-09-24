import React from 'react';

export const VideoPlayer = ({ url, title, poster, onClose }) => {
  return (
    <div className="video-player-overlay">
      <div className="video-player-header">
        <button className="video-back-btn" onClick={onClose}>
          <svg width="24" height="24" viewBox="0 0 24 24" fill="white"><path d="M20 11H7.83l5.59-5.59L12 4l-8 8 8 8 1.41-1.41L7.83 13H20v-2z"/></svg>
        </button>
        <div className="video-title">{title}</div>
      </div>
      <div className="video-player-container">
        <video 
            src={url} 
            poster={poster} 
            controls 
            autoPlay 
            style={{width: '100%', height: '100%', objectFit: 'contain', outline: 'none'}}
        />
      </div>
    </div>
  );
};
