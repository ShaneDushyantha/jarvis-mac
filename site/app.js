(() => {
  document.documentElement.classList.add('js');
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  const boot = document.querySelector('#boot-sequence');
  if (!reduced) window.setTimeout(() => boot.classList.add('complete'), 1650);
  else boot.classList.add('complete');

  const progress = document.querySelector('.scroll-progress i');
  const sectionReadout = document.querySelector('#section-readout');
  const clockReadout = document.querySelector('#clock-readout');
  const sectionNames = ['CORE', 'CAPABILITIES', 'DIRECTIVE', 'INTERFACE', 'MISSION', 'PRIVACY', 'DEPLOY'];

  function updateTelemetry() {
    const max = document.documentElement.scrollHeight - innerHeight;
    progress.style.width = `${max > 0 ? (scrollY / max) * 100 : 0}%`;
    const sections = [...document.querySelectorAll('main > section')];
    const active = sections.reduce((best, el, index) => Math.abs(el.getBoundingClientRect().top - innerHeight * .35) < best.distance ? { index, distance: Math.abs(el.getBoundingClientRect().top - innerHeight * .35) } : best, { index: 0, distance: Infinity });
    sectionReadout.textContent = sectionNames[Math.min(active.index, sectionNames.length - 1)];
  }
  updateTelemetry();
  addEventListener('scroll', updateTelemetry, { passive: true });
  setInterval(() => { clockReadout.textContent = new Date().toLocaleTimeString('en-GB', { hour12: false }); }, 1000);

  if (!reduced && matchMedia('(pointer:fine)').matches) {
    addEventListener('pointermove', event => {
      document.documentElement.style.setProperty('--mx', `${event.clientX}px`);
      document.documentElement.style.setProperty('--my', `${event.clientY}px`);
    }, { passive: true });
  }

  const canvas = document.querySelector('#particle-field');
  const ctx = canvas.getContext('2d');
  let particles = [];
  let width = 0;
  let height = 0;

  function resize() {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    width = window.innerWidth;
    height = window.innerHeight;
    canvas.width = width * dpr;
    canvas.height = height * dpr;
    canvas.style.width = `${width}px`;
    canvas.style.height = `${height}px`;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    particles = Array.from({ length: Math.min(85, Math.floor(width / 16)) }, () => ({
      x: Math.random() * width,
      y: Math.random() * height,
      r: Math.random() * 1.25 + .2,
      a: Math.random() * .45 + .06,
      v: Math.random() * .08 + .02
    }));
  }

  function draw() {
    ctx.clearRect(0, 0, width, height);
    for (const p of particles) {
      p.y -= p.v;
      if (p.y < -4) { p.y = height + 4; p.x = Math.random() * width; }
      ctx.beginPath();
      ctx.fillStyle = `rgba(66,216,255,${p.a})`;
      ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2);
      ctx.fill();
    }
    if (!reduced) requestAnimationFrame(draw);
  }

  resize();
  draw();
  window.addEventListener('resize', resize, { passive: true });

  const observer = new IntersectionObserver(entries => {
    entries.forEach(entry => {
      if (entry.isIntersecting) {
        entry.target.classList.add('visible');
        observer.unobserve(entry.target);
      }
    });
  }, { threshold: .12 });
  document.querySelectorAll('.reveal').forEach(el => observer.observe(el));

  const counters = document.querySelectorAll('[data-count]');
  const counterObserver = new IntersectionObserver(entries => entries.forEach(entry => {
    if (!entry.isIntersecting) return;
    const el = entry.target;
    const target = Number(el.dataset.count);
    if (reduced || target === 0) { el.textContent = target; return; }
    const started = performance.now();
    const tick = now => {
      const p = Math.min(1, (now - started) / 900);
      el.textContent = Math.round(target * (1 - Math.pow(1 - p, 3)));
      if (p < 1) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
    counterObserver.unobserve(el);
  }), { threshold: .8 });
  counters.forEach(counter => counterObserver.observe(counter));

  const commandResponses = {
    brief: ['BRIEF', 'Good morning, sir. Colombo is 27 degrees with light rain. Your first meeting begins at 9:30, and two pull requests await review.'],
    system: ['SYSTEM', 'All primary systems are nominal, sir. Battery is at 84 percent, thermal pressure is normal, and 312 gigabytes remain available.'],
    focus: ['FOCUS', 'Focus protocol engaged for 45 minutes, sir. Notifications are silenced and your selected work applications are ready.'],
    agents: ['AGENTS', 'Claude Code has completed its task. Codex is still active and will notify you when input is required, sir.']
  };
  const transcript = document.querySelector('.console-transcript');
  document.querySelectorAll('.command-pills button').forEach(button => button.addEventListener('click', () => {
    document.querySelectorAll('.command-pills button').forEach(item => item.classList.toggle('active', item === button));
    transcript.classList.add('changing');
    setTimeout(() => {
      const [code, response] = commandResponses[button.dataset.command];
      document.querySelector('#command-code').textContent = code;
      document.querySelector('#command-response').textContent = response;
      transcript.classList.remove('changing');
    }, 210);
  }));

  const presence = document.querySelector('.presence-story');
  const presenceSteps = [...document.querySelectorAll('.presence-steps article')];
  let activePresence = -1;
  function updatePresence() {
    if (!presence) return;
    const rect = presence.getBoundingClientRect();
    const travel = Math.max(1, presence.offsetHeight - innerHeight);
    const progress = Math.max(0, Math.min(.999, -rect.top / travel));
    const index = Math.min(presenceSteps.length - 1, Math.floor(progress * presenceSteps.length));
    if (index === activePresence) return;
    activePresence = index;
    const step = presenceSteps[index];
    presenceSteps.forEach((item, i) => item.classList.toggle('active', i === index));
    presence.dataset.scene = step.dataset.scene;
    document.querySelector('#presence-index').textContent = step.dataset.index;
    document.querySelector('#presence-title').textContent = step.dataset.title;
    document.querySelector('#presence-time').textContent = step.dataset.time;
    document.querySelector('#presence-weather').textContent = step.dataset.weather;
    document.querySelector('#presence-event').textContent = step.dataset.event;
    document.querySelector('#presence-mode').textContent = step.dataset.mode;
  }
  addEventListener('scroll', updatePresence, { passive: true });
  updatePresence();

  if (!reduced && matchMedia('(pointer:fine)').matches) {
    document.querySelectorAll('.capability, .screen-stage, .download-panel').forEach(card => {
      card.addEventListener('pointermove', event => {
        const rect = card.getBoundingClientRect();
        const x = (event.clientX - rect.left) / rect.width - .5;
        const y = (event.clientY - rect.top) / rect.height - .5;
        card.style.transform = `perspective(1100px) rotateX(${-y * 2.5}deg) rotateY(${x * 3.5}deg) translateY(-2px)`;
      });
      card.addEventListener('pointerleave', () => { card.style.transform = ''; });
    });
  }

  const audio = document.querySelector('#jarvis-audio');
  const demo = document.querySelector('#voice-demo');
  const label = demo.querySelector('.voice-label');
  demo.addEventListener('click', async () => {
    try {
      if (!audio.paused) {
        audio.pause();
        audio.currentTime = 0;
        document.body.classList.remove('audio-playing');
        label.textContent = 'Hear JARVIS';
        return;
      }
      await audio.play();
      document.body.classList.add('audio-playing');
      label.textContent = 'Playing voice';
    } catch {
      label.textContent = 'Audio unavailable';
    }
  });
  audio.addEventListener('ended', () => {
    document.body.classList.remove('audio-playing');
    label.textContent = 'Hear JARVIS';
  });

  const styleButtons = [...document.querySelectorAll('.style-selector button')];
  const stage = document.querySelector('.screen-stage');
  const styles = {
    core: ['Core display · Cyan', ''],
    globe: ['Hologlobe display · Amber compatible', 'hue-rotate(145deg) saturate(.9)'],
    ring: ['Holo Ring display · Ice White', 'saturate(.55) brightness(1.08)'],
    orb: ['Orb display · Emerald', 'hue-rotate(72deg) saturate(1.15)'],
    spectrum: ['Spectrum display · Crimson', 'hue-rotate(195deg) saturate(1.3)'],
    pulse: ['Pulse display · Amber', 'sepia(.35) hue-rotate(345deg) saturate(1.25)'],
    image: ['Your Image · reactive highlights', 'contrast(1.1) saturate(.8)']
  };
  styleButtons.forEach(button => button.addEventListener('click', () => {
    styleButtons.forEach(item => item.classList.remove('active'));
    button.classList.add('active');
    const [caption, filter] = styles[button.dataset.style];
    stage.querySelector('img').style.filter = filter;
    stage.querySelector('.screen-caption span').textContent = caption;
  }));

  document.querySelectorAll('a[href^="#"]').forEach(link => {
    link.addEventListener('click', event => {
      const target = document.querySelector(link.getAttribute('href'));
      if (!target) return;
      event.preventDefault();
      target.scrollIntoView({ behavior: reduced ? 'auto' : 'smooth' });
    });
  });
})();
