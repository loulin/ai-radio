interface AmbientBackgroundProps {
  active: boolean;
  voiceActive: boolean;
}

export function AmbientBackground({ active, voiceActive }: AmbientBackgroundProps) {
  return (
    <div
      className={`ambient-bg${active ? ' is-playing' : ''}${voiceActive ? ' is-voice' : ''}`}
      aria-hidden="true"
    >
      <div className="ambient-blob blob-1" />
      <div className="ambient-blob blob-2" />
      <div className="ambient-blob blob-3" />
      <div className="ambient-blob blob-4" />
      <div className="ambient-grain" />
    </div>
  );
}
