function D2 = modify(D,DEM,FD,varargin)
%MODIFY Modify a DIVIDEobj by mask, order, distance, or selection
%
% Syntax
%
%     D2 = modify(D,DEM,FD,'reach',[id1 id2])
%     D2 = modify(D,DEM,FD,'mask',M)
%     D2 = modify(D,DEM,FD,'distance',500)
%     D2 = modify(D,DEM,FD,'distance',[500 2000])
%     D2 = modify(D,DEM,FD,'order','>=3')
%     D2 = modify(D,DEM,FD,'interactive','reachselect')
%     D2 = modify(D,DEM,FD,'interactive','polyselect')
%     D2 = modify(D,DEM,FD,'interactive','rectselect')
%     D2 = modify(D,DEM,FD,'interactive','ellipseselect')
%
% Description
%
%     modify changes the geometry of a divide network to meet
%     different user-defined criteria. 
%
% Input arguments
%
%     D     DIVIDEobj
%     DEM   digital elevation model (GRIDobj)
%     FD    FLOWobj
%
%     Parameter name/value pairs
%
%     'reach'        two DIVIDEobj grid indices defining a connected reach
%     'mask'         logical mask, same size as DEM.Z. 
%     'order'        scalar or expression, e.g. 3, '>=3', '==2'
%     'distance'     scalar threshold or [min max] interval
%     'interactive'  'reachselect', 'polyselect', 'rectselect', 'ellipseselect'
%     'mode'         'single' or 'multi', used by reachselect
%     'plot'         show the final result over the DEM hillshade (default: true)
%
% Output arguments
%
%     D2    DIVIDEobj  
%
% Notes
%
%     To avoid connections across valley bottoms, shrink D before
%     interactive/reachselect selection.
%
% Example
%
%     DEM = GRIDobj('srtm_bigtujunga30m_utm11.tif');
%     FD  = FLOWobj(DEM);
%     ST  = STREAMobj(FD,flowacc(FD)>1000);
%     D   = DIVIDEobj(FD,ST);
%     D2  = modify(D,DEM,FD,'order',">2");
%
%     subplot(1,2,1)
%     plot(divorder(D))
%     subplot(1,2,2)
%     plot(D2)
%
% See also: GRIDobj, STREAMobj, DIVIDEobj, STREAMobj/modify
%
% Author: Bastien Mathieux (bastien.mathieux@gmail.com)
% Date: December, 2026

    %% Parse inputs

    p = inputParser;
    p.FunctionName = 'modify';

    addRequired(p,'D',@(x) isa(x,'DIVIDEobj'));
    addRequired(p,'DEM',@(x) isa(x,'GRIDobj'));
    addRequired(p,'FD',@(x) isa(x,'FLOWobj'));

    addParameter(p,'mode','single',@(x) ischar(x) && any(strcmpi(x,{'single','multi'})));
    addParameter(p,'interactive',[],@(x) isempty(x) || any(strcmpi(x,{'reachselect','polyselect','rectselect','ellipseselect'})));
    addParameter(p,'reach',[],@(x) isempty(x) || (isnumeric(x) && numel(x)==2));
    addParameter(p,'mask',[],@(x) isempty(x) || (islogical(x) && isequal(size(x),size(DEM.Z))));
    addParameter(p,'order',[]);
    addParameter(p,'distance',[],@(x) isnumeric(x) && numel(x)<=2);
    addParameter(p,'plot',true,@(x) islogical(x) && isscalar(x));

    parse(p,D,DEM,FD,varargin{:});

    opt = p.Results;
    imt = opt.interactive;

    %% Prepare divide object

    % Sort divide network if needed
    if ~D.issorted
        D = sort(D);
    end

    % Compute divide order if missing
    if isempty(D.ordertype) || ~any(D.ordertype)
        D = divorder(D,'topo');
    end

    %% Select or filter the divide network

    rch = false;
    if ~isempty(imt)

        imt = validatestring(imt,{'reachselect','polyselect','rectselect','ellipseselect'});

        % Use a dedicated figure and close it even if selection fails
        fig = figure('Color','w','Name','Divide selection','NumberTitle','off','Visible','on');
        cln = onCleanup(@() closeFig(fig));
        ax = axes('Parent',fig);
        ttl = imt;

        switch imt
            case 'reachselect'

                % Select one or several connected divide reaches
                IX = selectReach(D,DEM,opt.mode,ax);
                rch = true;
                ttl = sprintf('reachselect (%s)',opt.mode);

            otherwise

                % Select divide nodes inside a drawn polygon/rectangle/ellipse
                IX = selectShape(D,DEM,imt,ax);
                kp = ismember(D.IX,IX) | isnan(D.IX);
                IX = D.IX(kp);
        end

        clear cln

    elseif ~isempty(opt.reach)

        % Extract the connected shortest path between both divide indices
        IX = selectReachID(D,opt.reach);
        rch = true;
        ttl = 'Reach selection';

    elseif ~isempty(opt.mask)

        % Select divide nodes inside or touching the mask
        IX = selectMask(D,DEM,opt.mask);

        % Preserve NaN separators from the original DIVIDEobj
        kp = ismember(D.IX,IX) | isnan(D.IX);

        IX = D.IX(kp);
        ttl = 'Mask selection';

    elseif ~isempty(opt.distance)

        % Compute distance if missing
        if isempty(D.distance)
            D = divdist(D);
        end

        dr = opt.distance(:);

        % Evaluate a lower threshold or an inclusive distance interval
        if isscalar(dr)
            kp = D.distance > dr;
            ttl = sprintf('distance > %g',dr);
        else
            lo = min(dr);
            hi = max(dr);
            kp = D.distance >= lo & D.distance <= hi;
            ttl = sprintf('distance in [%g, %g]',lo,hi);
        end

        IX = D.IX(kp | isnan(D.IX));

    elseif ~isempty(opt.order)

        % Compute divide order if missing
        if isempty(D.order)
            D = divorder(D,'topo');
        end

        req = opt.order;

        % Numeric order keeps divides with order greater than req
        if isnumeric(req)

            kp = D.order > req;
            ttl = sprintf('order > %g',req);

        else

            % Expression order allows strings such as >=3, ==2, <4
            tok = regexp(strtrim(char(req)),'^(>=|<=|==|~=|>|<)\s*([-+]?\d+\.?\d*)$','tokens','once');

            if isempty(tok)
                error('modify:WrongOrderExpression','Use expressions such as ''>=3'', ''==2'', or ''<4''.')
            end

            op = tok{1};
            th = str2double(tok{2});
            ttl = sprintf('order %s %g',op,th);

            switch op
                case '>'
                    kp = D.order > th;
                case '>='
                    kp = D.order >= th;
                case '<'
                    kp = D.order < th;
                case '<='
                    kp = D.order <= th;
                case '=='
                    kp = D.order == th;
                case '~='
                    kp = D.order ~= th;
            end
        end

        IX = D.IX(kp | isnan(D.IX));

    else
        error('modify:NoOption', ...
            'Provide one option: ''reach'', ''interactive'', ''mask'', ''order'', or ''distance''.')
    end

    %% Rebuild and display the result

    D2 = rebuildD(D,FD,IX,rch);

    if opt.plot
        fig = figure('Name',ttl,'NumberTitle','off','Visible','on');
        ax = axes('Parent',fig);
        plotDEM(ax,DEM)
        if ~isempty(D2.IX)
            axes(ax)
            plot(D2,'style','plain');
        end
        legend(ax,'off')
        title(ax,ttl)
        drawnow
    end
end

%% SUBFUNCTIONS

function IX = selectReach(D,DEM,mod,ax)

    % Interactive selection of connected divide reach between two snapped nodes

    IX = [];
    ixn = D.IX(:);
    ixn = ixn(~isnan(ixn));
    if isempty(ixn)
        return
    end

    fig = ancestor(ax,'figure');
    plotDEM(ax,DEM)

    [xn,yn] = ind2coord(D,ixn);

    % Build graph used for shortest-path extraction
    [G,uix,map,cmp] = graphFromIX(D.size,D.IX);

    % Use the standard divide plot, then show every node available for snapping
    axes(ax)
    plot(D,'color',[0 0 0]);
    hold(ax,'on')
    scatter(ax,xn,yn,10,'.','MarkerEdgeColor',[0 0 0]);

    % Leave a small margin around the visible network and DEM
    lm = axis(ax);
    dx = (lm(2)-lm(1))/20;
    dy = (lm(4)-lm(3))/20;
    xlim(ax,lm(1:2)+[-dx dx])
    ylim(ax,lm(3:4)+[-dy dy])

    while isgraphics(fig,'figure')

        pth = [];
        hpath = [];

        % Pick the first and last snapped divide nodes
        try
            title(ax,'Set first divide node location')
            hp1 = drawpoint(ax,'Color',[0 1 0],'Deletable',false);
            if ~isgraphics(fig,'figure') || isempty(hp1) || ...
                    ~isvalid(hp1) || isempty(hp1.Position)
                break
            end
            hp1.Position = snapNode(hp1.Position);

            title(ax,'Set last divide node location')
            hp2 = drawpoint(ax,'Color',[1 0 0],'Deletable',false);
            if ~isgraphics(fig,'figure') || isempty(hp2) || ...
                    ~isvalid(hp2) || isempty(hp2.Position)
                break
            end
            hp2.Position = snapNode(hp2.Position);
        catch err
            if ~isgraphics(fig,'figure')
                break
            end
            rethrow(err)
        end

        % Update the preview during dragging and snap the marker on release
        addlistener(hp1,'MovingROI',@(~,~) drawPath());
        addlistener(hp2,'MovingROI',@(~,~) drawPath());
        addlistener(hp1,'ROIMoved',@snapPoint);
        addlistener(hp2,'ROIMoved',@snapPoint);
        drawPath()
        if ~isgraphics(fig,'figure')
            break
        end

        % Wait for a key press to accept the current reach
        title(ax,'Move divide nodes and press any key to extract reach')
        set(fig,'WindowKeyPressFcn',@(~,~) uiresume(fig))
        uiwait(fig)
        if ~isgraphics(fig,'figure')
            break
        end
        set(fig,'WindowKeyPressFcn',[])

        % Separate accepted reaches so they remain distinct when rebuilt
        if ~isempty(pth)
            IX = [IX; pth(:); NaN];
            set(hpath,'Color',[0.10 0.35 0.85],'LineWidth',2.2)
        end

        delete(hp1)
        delete(hp2)

        % Continue only if another reach is requested
        if strcmpi(mod,'single')
            break
        end
        q = questdlg('Select another reach?','','Yes','No','No');
        if ~strcmp(q,'Yes')
            break
        end
    end

    % Callbacks share the current endpoints, path and preview line.
    function [pos2,id] = snapNode(pos)

        % Snap clicked point to nearest divide node
        [~,id] = min((xn-pos(1)).^2 + (yn-pos(2)).^2);
        pos2 = [xn(id) yn(id)];
    end

    function snapPoint(h,~)

        % Move the marker onto the nearest divide node
        pos = snapNode(h.Position);
        if ~isequal(h.Position,pos)
            h.Position = pos;
        end
        drawPath()
    end

    function drawPath()

        % Update shortest path between both selected nodes
        p1 = hp1.Position;
        p2 = hp2.Position;

        [~,id1] = snapNode(p1);
        [~,id2] = snapNode(p2);

        pth = traceReach(ixn(id1),ixn(id2),G,uix,map,cmp);

        if isempty(pth)
            if isgraphics(hpath)
                set(hpath,'XData',nan,'YData',nan)
            end
            return
        end

        [xp,yp] = ind2coord(D,pth);

        if isgraphics(hpath)
            set(hpath,'XData',xp,'YData',yp)
        else
            hpath = line(ax,xp,yp,'Color',[1 0 0],'LineWidth',1.5);
        end

        drawnow limitrate nocallbacks
    end
end


function IX = selectShape(D,DEM,meth,ax)

    % Interactive polygon/rectangle/ellipse selection

    % Draw the divide network over the same background as reach selection
    plotDEM(ax,DEM)
    axes(ax)
    plot(D,'color',[0 0 0]);

    % Draw user-defined shape
    switch meth
        case 'polyselect'
            title(ax,'Draw the polygon, then double-click to close its outline')
            h = drawpolygon(ax);
        case 'rectselect'
            title(ax,'Click and drag to draw the selection rectangle')
            h = drawrectangle(ax);
        case 'ellipseselect'
            title(ax,'Click and drag to draw the selection ellipse')
            h = drawellipse(ax);
    end

    % Return an empty selection if drawing was cancelled
    IX = [];
    if isempty(h) || ~isvalid(h)
        return
    end

    % An ellipse uses Center while polygons and rectangles use Position.
    if strcmp(meth,'ellipseselect')
        pos = h.Center;
    else
        pos = h.Position;
    end
    if isempty(pos)
        return
    end

    % Let the user adjust the shape before confirming the selection
    title(ax,'Adjust the shape, then double-click inside it to confirm')
    wait(h)
    if ~isvalid(h) || ~isgraphics(ax,'axes')
        return
    end

    % Select divide nodes inside the drawn shape
    ix = D.IX(:);
    ok = ~isnan(ix);

    [x,y] = ind2coord(D,ix(ok));
    in = inROI(h,x,y);

    id = ix(ok);
    IX = unique(id(in),'stable');
end


function IX = selectReachID(D,id)
    %SELECTREACHID Extract a connected reach between two divide indices

    id = id(:);

    % Validate indices on the divide grid before querying the network
    if any(~isfinite(id)) || any(id ~= fix(id)) || ...
            any(id < 1) || any(id > prod(D.size))
        error('modify:InvalidReach', ...
            'Reach values must be valid DIVIDEobj grid indices.')
    end

    ix = D.IX(:);
    ix = ix(~isnan(ix));

    if ~all(ismember(id,ix))
        error('modify:ReachNodeNotFound', ...
            'Both reach indices must occur in D.IX.')
    end

    [G,uix,map,cmp] = graphFromIX(D.size,D.IX);
    IX = traceReach(id(1),id(2),G,uix,map,cmp);

    if isempty(IX)
        error('modify:DisconnectedReach', ...
            'The selected divide indices are not connected.')
    end
end


function IX = traceReach(id1,id2,G,uix,map,cmp)
    %TRACEREACH Return the shortest connected path between two divide indices

    IX = [];

    if id1 < 1 || id1 > numel(map) || ...
            id2 < 1 || id2 > numel(map)
        return
    end

    % Translate raster indices to graph node IDs and check connectivity
    ia = double(map(id1));
    ib = double(map(id2));

    if ia == 0 || ib == 0 || cmp(ia) ~= cmp(ib)
        return
    end

    [P,d] = shortestpath(G,ia,ib);

    if isempty(P) || isinf(d)
        return
    end

    IX = uix(P);
end


function [G,uix,map,cmp] = graphFromIX(sz,IX)

    % Convert DIVIDEobj index list to graph representation

    IX = IX(:);
    uix = unique(IX(~isnan(IX)),'stable');

    map = zeros(sz,'uint32');
    map(uix) = uint32(1:numel(uix));

    a = IX(1:end-1);
    b = IX(2:end);

    ok = ~isnan(a) & ~isnan(b) & a ~= b;
    id = find(ok);

    % Remove links crossing NaN breaks or non-neighbour cells
    if ~isempty(id)
        [ra,ca] = ind2sub(sz,a(id));
        [rb,cb] = ind2sub(sz,b(id));
        bad = abs(ra-rb) > 1 | abs(ca-cb) > 1;
        ok(id(bad)) = false;
    end

    s = double(map(a(ok)));
    t = double(map(b(ok)));

    % Build undirected graph
    if isempty(s)
        G = graph([],[],[],numel(uix));
    else
        E = unique(sort([s t],2),'rows','stable');
        G = graph(E(:,1),E(:,2),[],numel(uix));
    end

    cmp = conncomp(G);
end


function IX = selectMask(D,DEM,M)

    % Automatic mask selection, including boundary-touching divide nodes

    ix = D.IX(:);
    ok = ~isnan(ix);

    % Empty mask selects nothing
    if ~any(M(:))
        IX = [];
        return
    end

    % Full mask selects all divide nodes
    if all(M(:))
        IX = unique(ix(ok),'stable');
        return
    end

    % Expand mask by one cell to include boundary-touching divide nodes
    M = conv2(double(M),ones(3),'same') > 0;

    % Convert divide indices to coordinates, then query mask grid
    id = ix(ok);
    [x,y] = ind2coord(D,id);

    % The divide grid can extend beyond the DEM. Restore warnings on exit.
    w = warning;
    cln = onCleanup(@() warning(w));
    warning('off','TopoToolbox:outsidegrid')
    warning('off','TopoToolbox:coord2ind')
    idm = coord2ind(DEM,x,y);
    clear cln

    % Fast raster selection on DEM/mask grid
    in = false(size(id));
    kg = ~isnan(idm) & idm >= 1 & idm <= numel(M);
    in(kg) = M(idm(kg));

    % Polygon fallback only for nodes not already selected
    j = ~in;
    if any(j)
        in(j) = inMask(DEM,M,x(j),y(j));
    end

    IX = unique(id(in),'stable');
end


function in = inMask(DEM,M,x,y)

    % Convert logical mask to one or several polygons, then apply inpolygon

    % Obtain DEM coordinates, with raster indices as a fallback
    try
        gx = DEM.x;
        gy = DEM.y;
    catch
        try
            [gx,gy] = getcoordinates(DEM);
        catch
            [m,n] = size(DEM.Z);
            gx = 1:n;
            gy = 1:m;
        end
    end

    gx = gx(:)';
    gy = gy(:);

    % Make y increasing for contour extraction
    if numel(gy) > 1 && gy(2) < gy(1)
        gy = flipud(gy);
        M = flipud(M);
    end

    % Crop mask to speed up contour extraction
    [r,c] = find(M);

    r1 = max(min(r)-1,1);
    r2 = min(max(r)+1,size(M,1));
    c1 = max(min(c)-1,1);
    c2 = min(max(c)+1,size(M,2));

    M = M(r1:r2,c1:c2);
    gx = gx(c1:c2);
    gy = gy(r1:r2);

    dx = abs(median(diff(gx),'omitnan'));
    dy = abs(median(diff(gy),'omitnan'));

    % Pad mask so boundaries crossing the grid edge are closed
    gx = [gx(1)-dx gx gx(end)+dx];
    gy = [gy(1)-dy; gy; gy(end)+dy];

    Mp = false(size(M)+2);
    Mp(2:end-1,2:end-1) = M;

    % Extract mask boundary polygons
    C = contourc(gx,gy,double(Mp),[0.5 0.5]);

    in = false(size(x));
    bd = false(size(x));

    k = 1;

    while k < size(C,2)

        n = C(2,k);
        p = C(:,k+1:k+n)';

        if n > 2

            % Close current polygon
            if ~isequal(p(1,:),p(end,:))
                p(end+1,:) = p(1,:);
            end

            % Toggle the interior for each contour to account for holes
            [ii,on] = inpolygon(x,y,p(:,1),p(:,2));

            in = xor(in,ii & ~on);
            bd = bd | on;
        end

        k = k+n+1;
    end

    % Keep points exactly on polygon boundary
    in = in | bd;
end


function D2 = rebuildD(D,FD,IX,rch)

    % Preserve single nodes in reaches and require two nodes for a segment.

    D2 = D;
    if rch
        D2.IX = cleanIX(D.size,IX,1,false);
    else
        D2.IX = cleanIX(D.size,IX,2,true);
    end

    if isempty(D2.IX) || rch

        % Distance and order refer to the original network.
        D2.distance = [];
        D2.order = [];

        if isempty(D2.IX)
            D2.ep = [];
            D2.jct = [];
            D2.jctedg = [];
        else
            % Update reach topology from graph degrees without a full rebuild.
            [G,uix,~,~] = graphFromIX(D.size,D2.IX);
            dg = degree(G);
            D2.ep = uix(dg == 1);
            D2.jct = uix(dg > 2);
            D2.jctedg = dg(dg > 2);
            D2.issorted = false;
        end

        return
    end

    % Rebuild and sort the filtered network.
    D2 = divnet(D2,FD);
    D2 = sort(D2);

    % Recompute the attributes that were already present on the input.
    if ~isempty(D.distance)
        D2 = divdist(D2);
    end

    if ~isempty(D.order)
        D2 = divorder(D2,D.ordertype);
    end
end


function IX = cleanIX(sz,IX,nmin,gap)

    % Divide segments are stored as linear indices separated by NaNs.
    IX = IX(:);
    if isempty(IX) || all(isnan(IX))
        IX = IX(~isnan(IX));
        return
    end

    if gap
        % Filtering can leave a gap between consecutive retained indices.
        a = IX(1:end-1);
        b = IX(2:end);
        ok = ~isnan(a) & ~isnan(b);
        cut = false(size(a));

        [ra,ca] = ind2sub(sz,a(ok));
        [rb,cb] = ind2sub(sz,b(ok));
        cut(ok) = abs(ra-rb) > 1 | abs(ca-cb) > 1;

        if any(cut)
            % Shift later indices to leave a NaN at each new break.
            pos = (1:numel(IX))' + [0; cumsum(cut)];
            out = nan(numel(IX)+nnz(cut),1);
            out(pos) = IX;
            IX = out;
        end
    end

    % Include a closing separator, then count the cells in each segment.
    IX(end+1,1) = NaN;
    br = [0; find(isnan(IX))];
    cnt = diff(br);
    kp = cnt-1 >= nmin;

    if any(kp)
        % Keep each accepted segment together with its trailing separator.
        IX = IX(repelem(kp,cnt));
    else
        IX = [];
    end
end


function plotDEM(ax,DEM)

    % Draw the hillshade on the same axes as D.
    rgb = imageschs(DEM,[],'colormap',[0.7 0.7 0.7],'colorbar',false);
    [x,y] = getcoordinates(DEM);
    imagesc(ax,x,y,rgb);
    axis(ax,'xy')
    axis(ax,'image')
    box(ax,'on')
    hold(ax,'on')
end


function closeFig(fig)

    % Close the selection figure if it is still open
    if isgraphics(fig,'figure')
        delete(fig)
    end
end
