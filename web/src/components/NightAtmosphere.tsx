export type ExperienceStage = 'welcome' | 'onair' | 'voice';

interface NightAtmosphereProps {
  stage: ExperienceStage;
  drawerOpen: boolean;
}

/** One continuous photographic room, re-graded for each state of the night. */
export function NightAtmosphere({ stage, drawerOpen }: NightAtmosphereProps) {
  return (
    <div
      className={`night-atmosphere stage-${stage}${drawerOpen ? ' has-drawer' : ''}`}
      aria-hidden="true"
    >
      <img
        className="night-atmosphere__photo"
        src="/atmosphere/atmosphere_live.jpg"
        alt=""
        draggable={false}
        decoding="async"
      />
      <div className="night-atmosphere__color" />
      <div className="night-atmosphere__veil" />
      <div className="night-atmosphere__lamp" />
      <div className="night-atmosphere__vignette" />
      <div className="night-atmosphere__grain" />
    </div>
  );
}
