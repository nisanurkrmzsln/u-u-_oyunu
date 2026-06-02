function FlightSim3D_v2()
% =========================================================
%  KONTROLLER:
%   ↑ / ↓   : Pitch          ← / →  : Roll/Yaw
%   W / S   : Gaz aç/kapat   G      : Landing gear
%   Space   : Ateş           B      : Bomba bırak
%   C       : Kamera          ESC    : Duraklat
% =========================================================

    %% --- Ana figür ---
    fig = figure('Name','FlightSim3D v2.0',...
        'NumberTitle','off','Color',[0.04 0.07 0.12],...
        'KeyPressFcn',@onKeyDown,'KeyReleaseFcn',@onKeyUp,...
        'CloseRequestFcn',@onClose,...
        'MenuBar','none','ToolBar','none',...
        'Units','pixels','Position',[60 40 1200 750]);
    set(fig,'Renderer','opengl');

    %% --- 3D eksen ---
    ax = axes('Parent',fig,'Units','pixels','Position',[0 120 1200 630],...
        'Color',[0.06 0.12 0.22],...
        'XColor','none','YColor','none','ZColor','none',...
        'DataAspectRatio',[1 1 1],'Projection','perspective');
    hold(ax,'on');
    lighting(ax,'gouraud');
    set(ax,'CameraViewAngleMode','manual');
    camva(ax,60);

    %% --- HUD paneli ---
    hudPanel = uipanel('Parent',fig,...
        'Units','pixels','Position',[0 0 1200 120],...
        'BackgroundColor',[0.03 0.05 0.09],...
        'BorderType','line','HighlightColor',[0.15 0.30 0.50]);
    hud = buildHUDPanel(hudPanel);

    %% --- Durum ve sahne ---
    S  = initState();
    buildScene(ax);
    PH = buildPlayerModel(ax);

    % Düşman handle dizisi
    EH = struct('body',{},'wingL',{},'wingR',{},'tail',{});

    %% --- Görev yükle ---
    S = loadMission(S, 1);
    showMissionBrief(fig, S);

    %% --- Oyun zamanlayıcısı ---
    dt = 0.033;
    GT = timer('ExecutionMode','fixedRate','Period',dt,...
        'TimerFcn',@(~,~) gameLoop());
    start(GT);

    % ==========================================================
    %  OYUN DÖNGÜSÜ
    % ==========================================================
    function gameLoop()
        if ~isvalid(fig)||~isvalid(ax), stopGT(); return; end
        if ~S.running || S.paused,      return; end

        S  = physicsUpdate(S, dt);
        S  = enemyAI(S, dt);
        S  = bulletUpdate(S, dt);
        S  = particleUpdate(S, dt);
        S  = collisionCheck(S);
        S  = missionCheck(S);
        renderFrame();
        cameraUpdate();
        hudUpdate();

        S.frameN = S.frameN + 1;

        if S.hp <= 0,                          triggerEnd('UÇAK DÜŞTÜ');        end
        if S.fuel <= 0 && S.speed < 55,        triggerEnd('YAKIT TÜKENDİ');     end
    end

    % ==========================================================
    %  FİZİK
    % ==========================================================
    function S = physicsUpdate(S, dt)
        % Throttle
        if S.keys.W, S.throttle = min(1.0, S.throttle + 0.7*dt); end
        if S.keys.S, S.throttle = max(0.0, S.throttle - 0.7*dt); end
        S.afterburner = S.throttle > 0.92;
        S.fuel = max(0, S.fuel - S.throttle*(1 + S.afterburner)*0.22*dt);

        % Hız
        maxSpd = 270 + S.afterburner*130;
        S.speed = S.speed + ((50 + S.throttle*(maxSpd-50)) - S.speed)*0.045;
        S.stall = S.speed < 58 && S.pos(2) > 12;

        % Pitch & Roll
        pr = 0.022; rr = 0.032;
        if S.keys.up,    S.pitchV = min(S.pitchV + pr*1.2,  1.1); end
        if S.keys.down,  S.pitchV = max(S.pitchV - pr*1.2, -1.1); end
        if ~S.keys.up && ~S.keys.down, S.pitchV = S.pitchV*0.90; end
        if S.keys.left,  S.rollV  = min(S.rollV  + rr,  1.4); end
        if S.keys.right, S.rollV  = max(S.rollV  - rr, -1.4); end
        if ~S.keys.left && ~S.keys.right, S.rollV = S.rollV*0.88; end

        S.pitch = S.pitch + S.pitchV*dt;
        S.yaw   = S.yaw   - S.rollV*0.45*dt;
        S.roll  = S.roll  + S.rollV*dt;

        % Hareket
        fwd    = eulerFwd(S.pitch, S.yaw);
        grav   = 0.004*(1 - S.throttle*0.85)*(1 + 3*S.stall);
        fwd(2) = fwd(2) - grav;
        S.vel  = S.vel + (fwd*(S.speed/100*3.2) - S.vel)*0.055;
        S.pos  = S.pos + S.vel;
        S.pos(2) = max(S.gearDown*2+1, S.pos(2));

        % Landing gear toggle
        if S.keys.G_pressed
            S.gearDown   = ~S.gearDown;
            S.keys.G_pressed = false;
        end

        % Pist iniş kontrolü
        if S.gearDown && S.pos(2) < 5 && S.speed < 100
            S = checkLanding(S);
        end

        % Ateş
        if S.shootCd > 0, S.shootCd = S.shootCd - 1; end
        if S.keys.space && S.shootCd <= 0
            S = fireCannon(S);
            S.shootCd = 8;
        end

        % Bomba
        if S.keys.B && S.bombCd <= 0 && S.missionType == 2
            S = dropBomb(S);
            S.bombCd = 60;
        end
        if S.bombCd > 0, S.bombCd = S.bombCd - 1; end
        if S.invincible > 0, S.invincible = S.invincible - 1; end
    end

    % ==========================================================
    %  DÜŞMAN AI
    % ==========================================================
    function S = enemyAI(S, dt)
        for i = 1:length(S.enemies)
            e = S.enemies(i);
            if ~e.alive, continue; end

            toP  = S.pos - e.pos;
            dist = norm(toP) + 1e-6;
            dirP = toP / dist;

            switch e.type
                case 'fighter'
                    if dist < 160
                        perp = cross(dirP, [0 1 0]);
                        if norm(perp) > 1e-6, perp = perp/norm(perp); end
                        dir = dirP + perp*sin(S.frameN*0.05 + i)*0.45;
                    else
                        dir = dirP;
                    end
                    tRate = 0.035; spd = 1.8 + S.wave*0.25;

                case 'interceptor'
                    lead = S.pos + S.vel*38;
                    tL   = lead - e.pos;
                    dir  = tL / (norm(tL)+1e-6);
                    tRate = 0.045; spd = 2.2 + S.wave*0.2;

                otherwise % bomber
                    dir   = dirP;
                    tRate = 0.018; spd = 1.1;
            end

            e.vel = e.vel + (dir*spd*dt*60 - e.vel)*(tRate*dt*60);
            e.pos = e.pos + e.vel;
            e.pos(2) = max(8, e.pos(2));

            % Ateş
            e.shootTimer = e.shootTimer + dt;
            fireRate = max(1.0, 3.0 - S.wave*0.2);
            if e.shootTimer > fireRate && dist < 460
                edir = e.vel / (norm(e.vel)+1e-6);
                b    = makeBullet(e.pos + edir*10, edir*7, 'enemy');
                S.eBullets(end+1) = b;
                e.shootTimer = 0;
            end
            S.enemies(i) = e;
        end
    end

    % ==========================================================
    %  MERMİ & BOMBA GÜNCELLEMESİ
    % ==========================================================
    function S = bulletUpdate(S, dt)
        dead = false(1, length(S.bullets));
        for i = 1:length(S.bullets)
            S.bullets(i).pos  = S.bullets(i).pos  + S.bullets(i).vel;
            S.bullets(i).life = S.bullets(i).life - dt;
            if S.bullets(i).life <= 0, dead(i) = true; end
        end
        S.bullets(dead) = [];

        dead2 = false(1, length(S.eBullets));
        for i = 1:length(S.eBullets)
            S.eBullets(i).pos  = S.eBullets(i).pos  + S.eBullets(i).vel;
            S.eBullets(i).life = S.eBullets(i).life - dt;
            if S.eBullets(i).life <= 0, dead2(i) = true; end
        end
        S.eBullets(dead2) = [];

        % Bombalar
        for i = 1:length(S.bombs)
            if S.bombs(i).exploded, continue; end
            S.bombs(i).vel(2) = S.bombs(i).vel(2) - 0.15;
            S.bombs(i).pos    = S.bombs(i).pos + S.bombs(i).vel;
            S.bombs(i).life   = S.bombs(i).life - dt;
            if S.bombs(i).pos(2) <= 1 || S.bombs(i).life <= 0
                S.bombs(i).exploded = true;
                S = bigExplosion(S, S.bombs(i).pos, 55);
                if isfield(S,'targets')
                    for t = 1:length(S.targets)
                        if ~S.targets(t).destroyed
                            d2d = norm(S.bombs(i).pos([1 3]) - S.targets(t).pos([1 3]));
                            if d2d < 45
                                S.targets(t).destroyed = true;
                                S.score = S.score + 300;
                                S.missionProgress = S.missionProgress + 1;
                                S = bigExplosion(S, S.targets(t).pos+[0 6 0], 75);
                            end
                        end
                    end
                end
            end
        end
    end

    % ==========================================================
    %  PARÇACİK GÜNCELLEMESİ
    % ==========================================================
    function S = particleUpdate(S, dt)
        dead = false(1, length(S.particles));
        for i = 1:length(S.particles)
            S.particles(i).pos    = S.particles(i).pos + S.particles(i).vel;
            S.particles(i).vel(2) = S.particles(i).vel(2) - 0.04;
            S.particles(i).vel    = S.particles(i).vel * 0.96;
            S.particles(i).life   = S.particles(i).life - dt;
            if S.particles(i).life <= 0, dead(i) = true; end
        end
        S.particles(dead) = [];
    end

    % ==========================================================
    %  ÇARPIŞMA
    % ==========================================================
    function S = collisionCheck(S)
        deadB = false(1, length(S.bullets));
        for bi = 1:length(S.bullets)
            for ei = 1:length(S.enemies)
                if ~S.enemies(ei).alive, continue; end
                if norm(S.bullets(bi).pos - S.enemies(ei).pos) < 11
                    S.enemies(ei).hp = S.enemies(ei).hp - 1;
                    deadB(bi) = true;
                    S = spawnSpark(S, S.bullets(bi).pos);
                    if S.enemies(ei).hp <= 0
                        S.enemies(ei).alive = false;
                        S = bigExplosion(S, S.enemies(ei).pos, 60);
                        S.score  = S.score + 100*S.wave;
                        S.kills  = S.kills + 1;
                        if S.missionType == 1
                            S.missionProgress = S.missionProgress + 1;
                        end
                    end
                    break;
                end
            end
        end
        S.bullets(deadB) = [];

        if S.invincible == 0
            deadEB = false(1, length(S.eBullets));
            for i = 1:length(S.eBullets)
                if norm(S.eBullets(i).pos - S.pos) < 12
                    S.hp         = max(0, S.hp - 8);
                    S.invincible = 90;
                    S = spawnSpark(S, S.pos);
                    deadEB(i) = true;
                end
            end
            S.eBullets(deadEB) = [];

            for i = 1:length(S.enemies)
                if ~S.enemies(i).alive, continue; end
                if norm(S.enemies(i).pos - S.pos) < 14
                    S.hp         = max(0, S.hp - 25);
                    S.invincible = 120;
                    S = bigExplosion(S, S.pos, 40);
                end
            end
        end
    end

    % ==========================================================
    %  GÖREV
    % ==========================================================
    function S = loadMission(S, n)
        S.missionNum      = n;
        S.missionProgress = 0;
        S.missionComplete = false;
        switch n
            case 1
                S.missionType  = 1;
                S.missionGoal  = 5;
                S.missionTitle = 'GÖREV 1: HAVA ÜSTÜNLÜĞÜ';
                S.missionDesc  = '5 düşman uçağını imha et.';
            case 2
                S.missionType  = 2;
                S.missionGoal  = 3;
                S.missionTitle = 'GÖREV 2: STRATEJİK BOMBALAMA';
                S.missionDesc  = '3 kara hedefini bomba ile imha et. [ B tuşu ]';
                S = buildTargets(S);
            case 3
                S.missionType  = 3;
                S.missionGoal  = 1;
                S.missionTitle = 'GÖREV 3: GÜVENLİ İNİŞ';
                S.missionDesc  = 'Piste güvenli iniş yap. Hız < 80 kts, G tuşu ile gear aç.';
        end
        S = spawnWave(S);
    end

    function S = missionCheck(S)
        if S.missionComplete, return; end
        if S.missionProgress >= S.missionGoal
            S.missionComplete = true;
            S.score = S.score + 1000;
            if S.missionNum < 3
                S.missionNum = S.missionNum + 1;
                S = loadMission(S, S.missionNum);
                showMissionComplete(fig, S);
            else
                showVictory(fig, S);
                S.running = false;
            end
        end
    end

    function S = checkLanding(S)
        onRunway  = abs(S.pos(1)) < 22 && abs(S.pos(3)) < 350;
        lowSpeed  = S.speed < 85;
        level     = abs(S.pitchV) < 0.12 && abs(S.rollV) < 0.12;
        if onRunway && lowSpeed && level && S.missionType == 3
            S.missionProgress = 1;
            S.score = S.score + 500;
        elseif ~onRunway && S.pos(2) < 3
            S.hp = max(0, S.hp - 30);
        end
    end

    function S = buildTargets(S)
        S.targets = struct('pos',{},'destroyed',{});
        tpos = {[320 0 -210],[510 0 90],[-380 0 280]};
        for i = 1:3
            t.pos = tpos{i}; t.destroyed = false;
            S.targets(end+1) = t;
        end
    end

    function S = fireCannon(S)
        fwd   = eulerFwd(S.pitch, S.yaw);
        right = cross(fwd, [0 1 0]);
        if norm(right) < 1e-6, right = [1 0 0];
        else right = right/norm(right); end
        offs = {[0 0 0], right*3.5, -right*3.5};
        for k = 1:3
            b = makeBullet(S.pos + fwd*12 + offs{k}, fwd*15, 'player');
            S.bullets(end+1) = b;
        end
        if S.afterburner
            for k = 1:5
                S = spawnParticle(S, S.pos - fwd*8, [1 0.4 0.1], 0.5+rand*0.4);
            end
        end
    end

    function S = dropBomb(S)
        b.pos = S.pos; b.vel = S.vel + [0 -0.5 0];
        b.life = 9; b.exploded = false;
        S.bombs(end+1) = b;
    end

    function S = spawnWave(S)
        n = 3 + S.wave;
        types = {'fighter','interceptor','bomber'};
        for i = 1:n
            ang  = (i-1)/n * 2*pi;
            r    = 380 + rand*220;
            e.pos = S.pos + [cos(ang)*r, 55+rand*70, sin(ang)*r];
            e.vel = zeros(1,3);
            e.hp  = 2 + S.wave;
            e.maxHp = e.hp;
            e.type = types{min(3, 1+floor(rand*min(S.wave,3)))};
            e.shootTimer = rand*3;
            e.alive = true;
            S.enemies(end+1) = e;

            % Düşman grafik handle
            EH(end+1) = buildEnemyHandle(ax);
        end
        S.waveDelay = 0;
    end

    % ==========================================================
    %  RENDER
    % ==========================================================
    function renderFrame()
        % Oyuncu uçağı
        updatePlayerModel(PH, S);

        % Düşmanlar
        aliveIdx = find(arrayfun(@(e) e.alive, S.enemies));
        for k = 1:length(EH)
            setEnemyVis(EH(k), 'off');
        end
        for k = 1:length(aliveIdx)
            ei = aliveIdx(k);
            if k <= length(EH)
                updateEnemyHandle(EH(k), S.enemies(ei));
                setEnemyVis(EH(k), 'on');
            end
        end

        % Mermiler
        delete(findobj(ax,'Tag','blt'));
        for i = 1:length(S.bullets)
            p = S.bullets(i).pos;
            plot3(ax, p(1), p(3), p(2), 'o',...
                'MarkerSize',4,'MarkerFaceColor',[0.36 0.90 0.64],...
                'MarkerEdgeColor','none','Tag','blt');
        end
        for i = 1:length(S.eBullets)
            p = S.eBullets(i).pos;
            plot3(ax, p(1), p(3), p(2), 'o',...
                'MarkerSize',4,'MarkerFaceColor',[1.0 0.30 0.30],...
                'MarkerEdgeColor','none','Tag','blt');
        end
        for i = 1:length(S.bombs)
            if ~S.bombs(i).exploded
                p = S.bombs(i).pos;
                plot3(ax, p(1), p(3), p(2), 'd',...
                    'MarkerSize',7,'MarkerFaceColor',[0.9 0.75 0.1],...
                    'MarkerEdgeColor','none','Tag','blt');
            end
        end

        % Parçacıklar
        delete(findobj(ax,'Tag','ptcl'));
        nP = min(length(S.particles), 250);
        for i = 1:nP
            p  = S.particles(i);
            al = min(1, p.life/p.maxLife);
            plot3(ax, p.pos(1), p.pos(3), p.pos(2), 'o',...
                'MarkerSize', 2+floor(al*5),...
                'MarkerFaceColor', min(1, p.color*al + [0.04 0.07 0.11]*(1-al)),...
                'MarkerEdgeColor','none','Tag','ptcl');
        end

        % Görev hedefleri
        delete(findobj(ax,'Tag','tgt'));
        if isfield(S,'targets')
            for i = 1:length(S.targets)
                if ~S.targets(i).destroyed
                    tp = S.targets(i).pos;
                    plot3(ax, tp(1), tp(3), tp(2)+3, 's',...
                        'MarkerSize',16,'MarkerFaceColor',[0.85 0.70 0.10],...
                        'MarkerEdgeColor',[1 1 0],'LineWidth',1.5,'Tag','tgt');
                    text(ax, tp(1), tp(3), tp(2)+18, 'HEDEF',...
                        'Color',[1 1 0],'FontSize',8,'FontName','Courier New',...
                        'HorizontalAlignment','center','Tag','tgt');
                end
            end
        end

        drawnow limitrate;
    end

    function cameraUpdate()
        fwd = eulerFwd(S.pitch, S.yaw);
        switch S.camMode
            case 0  % Chase
                back = -fwd*38;
                cp   = S.pos + back + [0 13 0];
                ct   = S.pos + fwd*25;
            case 1  % Cockpit
                cp   = S.pos + fwd*4 + [0 2.5 0];
                ct   = S.pos + fwd*60;
            case 2  % Kanat
                right = cross(fwd,[0 1 0]);
                if norm(right) > 1e-6, right = right/norm(right); end
                cp   = S.pos + right*28 + [0 8 0] - fwd*10;
                ct   = S.pos;
            case 3  % Top-down
                cp   = S.pos + [0 220 60];
                ct   = S.pos;
        end
        set(ax,'CameraPosition',[cp(1) cp(3) cp(2)],...
               'CameraTarget',  [ct(1) ct(3) ct(2)]);
    end

    % ==========================================================
    %  HUD
    % ==========================================================
    function hudUpdate()
        spd = round(S.speed);
        alt = max(0, round(S.pos(2)*32));
        hdg = mod(round(atan2(S.vel(1), S.vel(3))*180/pi), 360);
        thr = round(S.throttle*100);

        set(hud.spd,     'String', sprintf('%d kts', spd));
        set(hud.alt,     'String', sprintf('%d ft',  alt));
        set(hud.hdg,     'String', sprintf('%03d°',  hdg));
        set(hud.thr,     'String', sprintf('%d%%',   thr), ...
            'ForegroundColor', thrColor(S.throttle, S.afterburner));
        set(hud.hp,      'String', sprintf('%d%%',   S.hp), ...
            'ForegroundColor', barColor(S.hp,   100));
        set(hud.fuel,    'String', sprintf('%d%%',   round(S.fuel)), ...
            'ForegroundColor', barColor(S.fuel, 100));
        set(hud.score,   'String', sprintf('%d',     S.score));
        set(hud.kills,   'String', sprintf('%d',     S.kills));
        set(hud.wave,    'String', sprintf('%d',     S.wave));
        set(hud.mission, 'String', sprintf('%d / %d', S.missionProgress, S.missionGoal));
        set(hud.gear,    'String', myTernary(S.gearDown,'▼ DOWN','▲ UP'), ...
            'ForegroundColor', myTernary(S.gearDown,[1 0.6 0.1],[0.36 0.8 0.64]));

        warn = '';
        warnCol = [1 0.3 0.3];
        if S.stall,        warn = '⚠  STALL !';        end
        if S.fuel   < 15,  warn = '⚠  YAKIT KRİTİK';  end
        if S.hp     < 25,  warn = '⚠  HASAR KRİTİK';  end
        if S.afterburner,  warn = '🔥  AFTERBURNER';   warnCol = [1 0.60 0.10]; end
        set(hud.warn, 'String', warn, 'ForegroundColor', warnCol);

        pct = S.missionProgress / max(1, S.missionGoal);
        set(hud.mbarFill, 'Position', [10 8 max(1, floor(pct*180)) 10]);
    end

    % ==========================================================
    %  OYUN BİTİŞ
    % ==========================================================
    function triggerEnd(msg)
        S.running = false;
        showEndScreen(fig, msg, S, @restartGame);
    end

    function restartGame()
        delete(findobj(fig,'Tag','overlay'));
        for i = 1:length(EH)
            if isvalid(EH(i).body), delete(EH(i).body); end
            if isvalid(EH(i).wingL), delete(EH(i).wingL); end
            if isvalid(EH(i).wingR), delete(EH(i).wingR); end
            if isvalid(EH(i).tail),  delete(EH(i).tail);  end
        end
        EH = struct('body',{},'wingL',{},'wingR',{},'tail',{});
        delete(findobj(ax,'Tag','blt'));
        delete(findobj(ax,'Tag','ptcl'));
        delete(findobj(ax,'Tag','tgt'));
        S = initState();
        S = loadMission(S, 1);
        showMissionBrief(fig, S);
        S.running = true;
    end

    % ==========================================================
    %  KLAVYE
    % ==========================================================
    function onKeyDown(~, evt)
        switch evt.Key
            case 'uparrow',    S.keys.up    = true;
            case 'downarrow',  S.keys.down  = true;
            case 'leftarrow',  S.keys.left  = true;
            case 'rightarrow', S.keys.right = true;
            case 'w',          S.keys.W     = true;
            case 's',          S.keys.S     = true;
            case 'space',      S.keys.space = true;
            case 'b',          S.keys.B     = true;
            case 'g',          S.keys.G_pressed = true;
            case 'c',          S.camMode = mod(S.camMode+1, 4);
            case 'escape',     S.paused = ~S.paused;
        end
    end

    function onKeyUp(~, evt)
        switch evt.Key
            case 'uparrow',    S.keys.up    = false;
            case 'downarrow',  S.keys.down  = false;
            case 'leftarrow',  S.keys.left  = false;
            case 'rightarrow', S.keys.right = false;
            case 'w',          S.keys.W     = false;
            case 's',          S.keys.S     = false;
            case 'space',      S.keys.space = false;
            case 'b',          S.keys.B     = false;
        end
    end

    function onClose(~,~)
        stopGT();
        delete(fig);
    end

    function stopGT()
        try
            if isvalid(GT), stop(GT); delete(GT); end
        catch
        end
    end

    % ==========================================================
    %  PATLAMA & PARÇACİKLAR
    % ==========================================================
    function S = bigExplosion(S, pos, n)
        cols = {[1 0.5 0.1],[1 0.85 0.2],[0.75 0.75 0.75],[1 0.3 0.1]};
        for k = 1:n
            c  = cols{mod(k,4)+1};
            sp = 0.8 + rand*4;
            a  = rand*2*pi; b2 = rand*pi;
            v  = [sin(b2)*cos(a)*sp, cos(b2)*sp*0.6, sin(b2)*sin(a)*sp];
            S  = spawnParticle(S, pos + randn(1,3)*2, c, 1.2+rand*1.5);
            S.particles(end).vel = v;
        end
    end

    function S = spawnSpark(S, pos)
        for k = 1:8
            S = spawnParticle(S, pos, [1 0.9 0.5], 0.3+rand*0.3);
        end
    end

    function S = spawnParticle(S, pos, color, life)
        p.pos     = pos;
        p.vel     = randn(1,3)*0.5;
        p.color   = color;
        p.life    = life;
        p.maxLife = life;
        S.particles(end+1) = p;
    end

end % FlightSim3D_v2


% ==============================================================
%  BAĞIMSIZ YARDIMCI FONKSİYONLAR
% ==============================================================

function S = initState()
    S.pos       = [0 130 0];
    S.vel       = [0 0 -2.5];
    S.pitch     = 0;   S.yaw     = 0;   S.roll  = 0;
    S.pitchV    = 0;   S.rollV   = 0;
    S.speed     = 90;  S.throttle = 0.45;
    S.hp        = 100; S.fuel    = 100;
    S.invincible = 0;  S.shootCd = 0;   S.bombCd = 0;
    S.score     = 0;   S.wave    = 1;   S.kills  = 0;
    S.camMode   = 0;   S.frameN  = 0;
    S.running   = true;  S.paused = false;
    S.gearDown  = false; S.afterburner = false; S.stall = false;
    S.waveDelay = 0;
    S.missionNum = 1;   S.missionType = 1;
    S.missionProgress = 0; S.missionGoal = 5;
    S.missionTitle = ''; S.missionDesc = ''; S.missionComplete = false;
    S.bullets   = struct('pos',{},'vel',{},'life',{},'owner',{});
    S.eBullets  = struct('pos',{},'vel',{},'life',{},'owner',{});
    S.bombs     = struct('pos',{},'vel',{},'life',{},'exploded',{});
    S.enemies   = struct('pos',{},'vel',{},'hp',{},'maxHp',{},...
                         'type',{},'shootTimer',{},'alive',{});
    S.particles = struct('pos',{},'vel',{},'color',{},'life',{},'maxLife',{});
    S.targets   = struct('pos',{},'destroyed',{});
    S.keys.up = false; S.keys.down  = false; S.keys.left  = false;
    S.keys.right = false; S.keys.W = false;  S.keys.S     = false;
    S.keys.space = false; S.keys.B = false;  S.keys.G_pressed = false;
end

% --------------------------------------------------------------
function fwd = eulerFwd(pitch, yaw)
    fwd = [cos(pitch)*cos(yaw), sin(pitch), cos(pitch)*sin(yaw)];
    n   = norm(fwd);
    if n > 1e-6, fwd = fwd/n; end
end

% --------------------------------------------------------------
function b = makeBullet(pos, vel, owner)
    b.pos   = pos;
    b.vel   = vel;
    b.life  = 2.8;
    b.owner = owner;
end

% --------------------------------------------------------------
function buildScene(ax)
    set(ax,'Color',[0.10 0.18 0.38]);

    % Zemin
    [Xg,Zg] = meshgrid(-2500:175:2500, -2500:175:2500);
    Yg = 12*sin(Xg/280).*cos(Zg/230) + 6*sin(Xg/70+Zg/80);
    Yg(abs(Xg) < 160 & abs(Zg) < 520) = 0;
    surf(ax, Xg, Zg, Yg, ...
        'FaceColor',[0.20 0.38 0.16],'EdgeColor','none',...
        'FaceLighting','gouraud','SpecularStrength',0.08);

    % Su
    fill3(ax, [-1200 1200 1200 -1200]+2100, ...
              [-1200 -1200 1200 1200], ...
              [-0.4 -0.4 -0.4 -0.4], ...
        [0.09 0.25 0.52],'EdgeColor','none','FaceAlpha',0.80,...
        'FaceLighting','gouraud');

    % Pist zemini
    fill3(ax, [-22 22 22 -22], [-320 -320 320 320], [0.1 0.1 0.1 0.1], ...
        [0.20 0.20 0.20],'EdgeColor','none');
    for z = -300:40:300
        fill3(ax, [-2.5 2.5 2.5 -2.5],[z z z+20 z+20],[0.15 0.15 0.15 0.15],...
            [0.92 0.92 0.92],'EdgeColor','none');
    end
    for x = -18:6:18
        fill3(ax,[x x+4 x+4 x],[-318 -318 -305 -305],[0.2 0.2 0.2 0.2],...
            'white','EdgeColor','none');
        fill3(ax,[x x+4 x+4 x],[305 305 318 318],[0.2 0.2 0.2 0.2],...
            'white','EdgeColor','none');
    end

    % Işıklar
    light(ax,'Position',[800 500 -600],'Style','infinite','Color',[1.0 0.92 0.75]);
    light(ax,'Position',[-200 -300 200],'Style','infinite','Color',[0.18 0.22 0.38]);

    % Ağaçlar
    rng(7);
    for i = 1:90
        tx = (rand-0.5)*3400; tz = (rand-0.5)*3400;
        if abs(tx) < 200 && abs(tz) < 420, continue; end
        th = 12+rand*26;
        [Xc,Zc,Yc] = cylinder([1.2 0.5], 6);
        surf(ax, Xc*2+tx, Zc*2+tz, Yc*th, ...
            'FaceColor',[0.26+rand*0.08 0.13+rand*0.05 0.06],...
            'EdgeColor','none','FaceLighting','gouraud');
        [Xco,Zco,Yco] = cylinder([5+rand*2 0], 7);
        surf(ax, Xco*(3.5+rand*2)+tx, Zco*(3.5+rand*2)+tz, Yco*(9+rand*8)+th,...
            'FaceColor',[0.13+rand*0.09 0.36+rand*0.11 0.12],...
            'EdgeColor','none','FaceLighting','gouraud');
    end

    % Binalar
    rng(13);
    for i = 1:14
        bx = -950+rand*1900; bz = -800+rand*1600;
        if abs(bx) < 250 && abs(bz) < 500, continue; end
        bh = 12+rand*28; bw = 8+rand*16; bd = bw*0.8;
        drawBox(ax, bx, 0, bz, bw, bh, bd, [0.42+rand*0.12 0.38+rand*0.08 0.30+rand*0.06]);
    end

    % Kontrol kulesi
    drawBox(ax,-120, 0,-380, 10, 45, 10,[0.55 0.52 0.48]);
    drawBox(ax,-120,45,-380, 18,  8, 18,[0.60 0.58 0.55]);

    % Bulutlar
    rng(99);
    for i = 1:22
        cx = (rand-0.5)*4000; cz = (rand-0.5)*4000; cy = 185+rand*270;
        for j = 1:4+floor(rand*4)
            r2 = 20+rand*48; ox = (rand-0.5)*75; oz = (rand-0.5)*50;
            [Xs,Zs,Ys] = sphere(8);
            surf(ax, Xs*r2+cx+ox, Zs*r2+cz+oz, Ys*r2*0.48+cy,...
                'FaceColor',[0.88 0.93 0.98],'EdgeColor','none',...
                'FaceAlpha',0.20,'FaceLighting','none');
        end
    end

    axis(ax,'off');
    xlim(ax,[-3500 3500]); ylim(ax,[-3500 3500]); zlim(ax,[-5 900]);
end

% --------------------------------------------------------------
function drawBox(ax, cx, cy, cz, w, h, d, color)
    hw = w/2; hd = d/2;
    fill3(ax,[cx-hw cx+hw cx+hw cx-hw],[cz-hd cz-hd cz+hd cz+hd],...
        [cy+h cy+h cy+h cy+h], color,'EdgeColor',color*0.7);
    fill3(ax,[cx-hw cx+hw cx+hw cx-hw],[cz-hd cz-hd cz-hd cz-hd],...
        [cy cy cy+h cy+h], color*0.85,'EdgeColor','none');
    fill3(ax,[cx-hw cx+hw cx+hw cx-hw],[cz+hd cz+hd cz+hd cz+hd],...
        [cy cy cy+h cy+h], color*0.90,'EdgeColor','none');
    fill3(ax,[cx-hw cx-hw cx-hw cx-hw],[cz-hd cz+hd cz+hd cz-hd],...
        [cy cy cy+h cy+h], color*0.80,'EdgeColor','none');
    fill3(ax,[cx+hw cx+hw cx+hw cx+hw],[cz-hd cz+hd cz+hd cz-hd],...
        [cy cy cy+h cy+h], color*0.75,'EdgeColor','none');
end

% --------------------------------------------------------------
function h = buildPlayerModel(ax)
    c1 = [0.44 0.58 0.74];
    c2 = [0.28 0.40 0.55];
    cg = [0.36 0.80 0.64];

    t  = linspace(0,2*pi,10); t = t(1:end-1);
    xb = [cos(t)*1.2; cos(t)*0.7];
    yb = [-5*ones(1,9); 5*ones(1,9)];
    zb = [sin(t)*0.50; sin(t)*0.40];
    h.body = surf(ax, xb, yb, zb,'FaceColor',c1,'EdgeColor','none','FaceLighting','gouraud');

    [Xn,Yn,Zn] = cylinder([0 0.7], 8);
    h.nose = surf(ax, Xn*1.2, Yn*5+5, Zn*0.5,...
        'FaceColor',c2,'EdgeColor','none','FaceLighting','gouraud');

    h.wingL = patch(ax,'XData',[-1 -8 -6  0],'YData',[0 1 -1 -1],...
        'ZData',[0  1  0 -0.3],'FaceColor',c1,'EdgeColor',c2,'LineWidth',0.5);
    h.wingR = patch(ax,'XData',[ 1  8  6  0],'YData',[0 1 -1 -1],...
        'ZData',[0  1  0 -0.3],'FaceColor',c1,'EdgeColor',c2,'LineWidth',0.5);

    h.vfin = patch(ax,'XData',[-1.5 -4 -4 -1.5],'YData',[0 0 0 0],...
        'ZData',[0.3 0.3 2.2 1.5],'FaceColor',c2,'EdgeColor','none');

    [Xc,Yc,Zc] = sphere(6);
    h.cockpit = surf(ax, Xc*1.1, Yc*1.8+2.5, Zc*0.65+0.55,...
        'FaceColor',cg,'EdgeColor','none','FaceAlpha',0.52,'FaceLighting','none');

    h.exhaust = plot3(ax,0,0,120,'o','MarkerSize',10,...
        'MarkerFaceColor',[1 0.5 0.1],'MarkerEdgeColor','none','Tag','exhaust');
end

% --------------------------------------------------------------
function updatePlayerModel(h, S)
    cx = S.pos(1); cy = S.pos(2); cz = S.pos(3);
    fwd   = eulerFwd(S.pitch, S.yaw);
    right = cross(fwd,[0 1 0]);
    if norm(right) < 1e-6, right=[1 0 0]; else right=right/norm(right); end
    up = cross(right, fwd);
    R  = [right; fwd; up]';

    function out = tx(lx,ly,lz)
        lo  = [lx(:)'; ly(:)'; lz(:)'];
        wd  = R*lo;
        out = [wd(1,:)+cx; wd(2,:)+cz; wd(3,:)+cy];
    end

    % Gövde
    t  = linspace(0,2*pi,10); t=t(1:end-1);
    xb = [cos(t)*1.2; cos(t)*0.7];
    yb = [-5*ones(1,9); 5*ones(1,9)];
    zb = [sin(t)*0.50; sin(t)*0.40];
    for row = 1:2
        for col = 1:9
            lp = tx(xb(row,col), yb(row,col), zb(row,col));
            xb(row,col)=lp(1); yb(row,col)=lp(2); zb(row,col)=lp(3);
        end
    end
    set(h.body,'XData',xb,'YData',yb,'ZData',zb);

    % Burun
    [Xn,Yn,Zn] = cylinder([0 0.7],8);
    for i = 1:numel(Xn)
        lp=tx(Xn(i)*1.2, Yn(i)*5+5, Zn(i)*0.5);
        Xn(i)=lp(1); Yn(i)=lp(2); Zn(i)=lp(3);
    end
    set(h.nose,'XData',Xn,'YData',Yn,'ZData',Zn);

    % Kanatlar
    r    = S.roll;
    wlx  = [-1 -8 -6  0]; wly = [0 1 -1 -1];
    wlzL = [0  1  0 -0.3] + r*[0.5 3 2 0];
    wlzR = [0  1  0 -0.3] - r*[0.5 3 2 0];
    wrx  = [ 1  8  6  0];
    wdL  = tx(wlx, wly,  wlzL);
    wdR  = tx(wrx, wly,  wlzR);
    set(h.wingL,'XData',wdL(1,:),'YData',wdL(2,:),'ZData',wdL(3,:));
    set(h.wingR,'XData',wdR(1,:),'YData',wdR(2,:),'ZData',wdR(3,:));

    % Dikey kuyruk
    vd = tx([-1.5 -4 -4 -1.5],[0 0 0 0],[0.3 0.3 2.2 1.5]);
    set(h.vfin,'XData',vd(1,:),'YData',vd(2,:),'ZData',vd(3,:));

    % Cockpit
    [Xc,Yc,Zc] = sphere(6);
    for i = 1:numel(Xc)
        lp=tx(Xc(i)*1.1, Yc(i)*1.8+2.5, Zc(i)*0.65+0.55);
        Xc(i)=lp(1); Yc(i)=lp(2); Zc(i)=lp(3);
    end
    set(h.cockpit,'XData',Xc,'YData',Yc,'ZData',Zc);

    % Egzoz
    ep     = tx(-6, 0, 0);
    exA    = 0.4 + S.throttle*0.6 + sin(S.frameN*0.4)*0.1;
    exSz   = 8 + S.throttle*10 + S.afterburner*6;
    exCol  = [1, 0.3+0.4*S.throttle, 0.05];
    if ~S.afterburner, exCol=[1 0.55 0.15]; exSz=exSz*0.6; end
    set(h.exhaust,'XData',ep(1),'YData',ep(2),'ZData',ep(3),...
        'MarkerSize',exSz,...
        'MarkerFaceColor', min(1, exCol*exA + [0.04 0.07 0.12]*(1-exA)));
end

% --------------------------------------------------------------
function h = buildEnemyHandle(ax)
    h.body  = plot3(ax,0,0,0,'d','MarkerSize',11,...
        'MarkerFaceColor',[0.80 0.18 0.18],'MarkerEdgeColor',[1 0.4 0.4],'Tag','enemy');
    h.wingL = plot3(ax,[0 -7],[0 0],[0 0],'-',...
        'Color',[0.70 0.15 0.15],'LineWidth',3,'Tag','enemy');
    h.wingR = plot3(ax,[0  7],[0 0],[0 0],'-',...
        'Color',[0.70 0.15 0.15],'LineWidth',3,'Tag','enemy');
    h.tail  = plot3(ax,[0 -4],[0 0],[0 2],'-',...
        'Color',[0.55 0.12 0.12],'LineWidth',2,'Tag','enemy');
end

function updateEnemyHandle(h, e)
    p   = e.pos;
    yaw = atan2(e.vel(1), e.vel(3)+1e-6);
    set(h.body, 'XData',p(1),'YData',p(3),'ZData',p(2));
    set(h.wingL,'XData',p(1)+[0 -7*cos(yaw)],'YData',p(3)+[0 -7*sin(yaw)],'ZData',p(2)+[0 0]);
    set(h.wingR,'XData',p(1)+[0  7*cos(yaw)],'YData',p(3)+[0  7*sin(yaw)],'ZData',p(2)+[0 0]);
    set(h.tail, 'XData',p(1)+[0 -3*cos(yaw)],'YData',p(3)+[0 -3*sin(yaw)],'ZData',p(2)+[0 3]);
end

function setEnemyVis(h, v)
    set(h.body,'Visible',v); set(h.wingL,'Visible',v);
    set(h.wingR,'Visible',v); set(h.tail,'Visible',v);
end

% --------------------------------------------------------------
function hud = buildHUDPanel(panel)
    bg = [0.03 0.05 0.09];
    fg = [0.36 0.80 0.64];
    lb = [0.22 0.48 0.76];

    cols   = {'AIRSPEED','ALTITUDE','HEADING','THROTTLE','HP','FUEL','SCORE','KILLS','WAVE','MISSION','GEAR'};
    fnames = {'spd','alt','hdg','thr','hp','fuel','score','kills','wave','mission','gear'};
    inits  = {'0 kts','0 ft','000°','45%','100%','100%','0','0','1','0/5','▲ UP'};
    xs     = [10 120 230 330 430 530 630 720 810 900 1010];
    ws     = [105 105 95  95  95  95  85  85  85  105 120];

    for i = 1:length(cols)
        uicontrol(panel,'Style','text','Units','pixels',...
            'Position',[xs(i) 90 ws(i) 20],...
            'String',cols{i},'FontSize',7,'FontName','Courier New',...
            'ForegroundColor',lb,'BackgroundColor',bg);
        hud.(fnames{i}) = uicontrol(panel,'Style','text','Units','pixels',...
            'Position',[xs(i) 62 ws(i) 26],...
            'String',inits{i},'FontSize',13,'FontName','Courier New','FontWeight','bold',...
            'ForegroundColor',fg,'BackgroundColor',bg);
    end

    hud.warn = uicontrol(panel,'Style','text','Units','pixels',...
        'Position',[430 32 340 22],...
        'String','','FontSize',11,'FontName','Courier New','FontWeight','bold',...
        'ForegroundColor',[1 0.3 0.3],'BackgroundColor',bg);

    uicontrol(panel,'Style','text','Units','pixels','Position',[10 22 200 12],...
        'String','GÖREV İLERLEME','FontSize',7,'FontName','Courier New',...
        'ForegroundColor',lb,'BackgroundColor',bg);
    uicontrol(panel,'Style','frame','Units','pixels','Position',[10 8 200 12],...
        'BackgroundColor',[0.08 0.14 0.22],'ForegroundColor',[0.15 0.28 0.45]);
    hud.mbarFill = uicontrol(panel,'Style','frame','Units','pixels',...
        'Position',[10 8 1 10],...
        'BackgroundColor',[0.36 0.80 0.64],'ForegroundColor',[0.36 0.80 0.64]);

    % Kontrol ipuçları
    uicontrol(panel,'Style','text','Units','pixels','Position',[240 8 420 22],...
        'String','↑↓ Pitch  ←→ Roll  W/S Gaz  Space Ateş  B Bomba  G Gear  C Kamera  ESC Duraklat',...
        'FontSize',8,'FontName','Courier New',...
        'ForegroundColor',[0.30 0.45 0.62],'BackgroundColor',bg);
end

% --------------------------------------------------------------
function showMissionBrief(fig, S)
    ov = uipanel('Parent',fig,'Units','pixels','Position',[250 200 700 310],...
        'BackgroundColor',[0.04 0.08 0.14],...
        'HighlightColor',[0.20 0.40 0.65],'Tag','overlay');
    uicontrol(ov,'Style','text','Units','pixels','Position',[0 235 700 55],...
        'String',S.missionTitle,'FontSize',17,'FontName','Courier New','FontWeight','bold',...
        'ForegroundColor',[0.36 0.80 0.64],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','text','Units','pixels','Position',[30 155 640 70],...
        'String',S.missionDesc,'FontSize',12,'FontName','Courier New',...
        'ForegroundColor',[0.65 0.80 0.95],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','text','Units','pixels','Position',[30 95 640 50],...
        'String','↑↓ Pitch  |  ←→ Roll  |  W/S Gaz  |  Space Ateş  |  B Bomba  |  G Gear  |  C Kamera',...
        'FontSize',9,'FontName','Courier New',...
        'ForegroundColor',[0.40 0.55 0.72],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','pushbutton','Units','pixels','Position',[250 18 200 50],...
        'String','▶  GÖREVE BAŞLA','FontSize',12,'FontName','Courier New','FontWeight','bold',...
        'ForegroundColor',[0.36 0.80 0.64],'BackgroundColor',[0.06 0.14 0.26],...
        'Callback',@(~,~) delete(ov));
end

function showMissionComplete(fig, S)
    ov = uipanel('Parent',fig,'Units','pixels','Position',[300 250 600 240],...
        'BackgroundColor',[0.04 0.08 0.14],...
        'HighlightColor',[0.20 0.65 0.35],'Tag','overlay');
    uicontrol(ov,'Style','text','Units','pixels','Position',[0 170 600 50],...
        'String','✓  GÖREV TAMAMLANDI!','FontSize',18,'FontName','Courier New','FontWeight','bold',...
        'ForegroundColor',[0.36 0.80 0.64],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','text','Units','pixels','Position',[30 110 540 50],...
        'String',sprintf('+1000 PUAN  |  Toplam Skor: %d', S.score),...
        'FontSize',12,'FontName','Courier New',...
        'ForegroundColor',[0.94 0.78 0.30],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','text','Units','pixels','Position',[30 65 540 40],...
        'String',sprintf('Sıradaki: %s', S.missionTitle),...
        'FontSize',10,'FontName','Courier New',...
        'ForegroundColor',[0.65 0.80 0.95],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','pushbutton','Units','pixels','Position',[200 12 200 44],...
        'String','▶  DEVAM','FontSize',12,'FontName','Courier New',...
        'ForegroundColor',[0.36 0.80 0.64],'BackgroundColor',[0.06 0.14 0.26],...
        'Callback',@(~,~) delete(ov));
end

function showVictory(fig, S)
    ov = uipanel('Parent',fig,'Units','pixels','Position',[250 200 700 300],...
        'BackgroundColor',[0.04 0.08 0.14],...
        'HighlightColor',[0.94 0.78 0.20],'Tag','overlay');
    uicontrol(ov,'Style','text','Units','pixels','Position',[0 220 700 55],...
        'String','★  TÜM GÖREVLER TAMAMLANDI!  ★',...
        'FontSize',16,'FontName','Courier New','FontWeight','bold',...
        'ForegroundColor',[0.94 0.78 0.20],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','text','Units','pixels','Position',[50 140 600 70],...
        'String',sprintf('TOPLAM SKOR: %d\nİMHA: %d  |  DALGA: %d',S.score,S.kills,S.wave),...
        'FontSize',14,'FontName','Courier New',...
        'ForegroundColor',[0.36 0.80 0.64],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','pushbutton','Units','pixels','Position',[250 18 200 50],...
        'String','▶  TEKRAR OYNA','FontSize',12,'FontName','Courier New',...
        'ForegroundColor',[0.36 0.80 0.64],'BackgroundColor',[0.06 0.14 0.26],...
        'Callback',@(~,~) delete(ov));
end

function showEndScreen(fig, msg, S, restartCB)
    ov = uipanel('Parent',fig,'Units','pixels','Position',[300 220 600 280],...
        'BackgroundColor',[0.04 0.08 0.14],...
        'HighlightColor',[0.65 0.18 0.18],'Tag','overlay');
    uicontrol(ov,'Style','text','Units','pixels','Position',[0 210 600 50],...
        'String',msg,'FontSize',19,'FontName','Courier New','FontWeight','bold',...
        'ForegroundColor',[0.90 0.28 0.28],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','text','Units','pixels','Position',[30 135 540 65],...
        'String',sprintf('SKOR: %d   |   GÖREV: %d   |   İMHA: %d',...
        S.score, S.missionNum, S.kills),...
        'FontSize',12,'FontName','Courier New',...
        'ForegroundColor',[0.65 0.80 0.95],'BackgroundColor',[0.04 0.08 0.14]);
    uicontrol(ov,'Style','pushbutton','Units','pixels','Position',[160 25 280 52],...
        'String','▶  TEKRAR UÇUŞ','FontSize',13,'FontName','Courier New','FontWeight','bold',...
        'ForegroundColor',[0.36 0.80 0.64],'BackgroundColor',[0.06 0.14 0.26],...
        'Callback',@(~,~) restartCB());
end

% --------------------------------------------------------------
function c = barColor(val, mx)
    r = val/mx;
    if     r > 0.6, c = [0.36 0.80 0.64];
    elseif r > 0.3, c = [0.94 0.62 0.15];
    else,           c = [0.90 0.28 0.28];
    end
end

function c = thrColor(thr, ab)
    if     ab,      c = [1.00 0.45 0.10];
    elseif thr>0.7, c = [0.36 0.80 0.64];
    else,           c = [0.52 0.68 0.86];
    end
end

function r = myTernary(cond, a, b)
    if cond, r = a; else, r = b; end
end
