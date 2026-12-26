function DEM = readgem15(options)

%READGEM15 Read Google GEM-15 elevation data (15 m)
%
% Syntax
%
%     DEM = readgem15
%     DEM = readgem15('extent',[west east south north])
%     DEM = readgem15('extent',DEM2)
%     DEM = readgem15(pn,pv,...)
%
% Description
%
%     readgem15 downloads elevation data from GEM-15, Google's near-global
%     elevation models with a cell size of 15 m, for an extent given in
%     geographic coordinates. The function requires an internet connection
%     and the Mapping Toolbox, but no account and no API key.
%
%     GEM-15 is stored in tiles of 1x1 degree. Each tile is a cloud-
%     optimized geotiff in its UTM zone. readgem15 downloads only those
%     parts of the tiles that are required. The returned grid is in the UTM
%     zone of the tile closest to the center of the extent. Data from other
%     UTM zones are projected to it using bilinear interpolation.
%
%     The data cover the land between 60 degrees south and 84 degrees north,
%     except Russia, China, Mongolia, Greenland and Antarctica. Water
%     bodies, snow and ice, and some areas of dense forest have no data and
%     are nan. Elevations are in meters above the EGM2008 geoid.
%
%     Google labels the data as experimental. They are licensed under
%     CC BY 4.0 and require the attribution "This dataset is produced by
%     Google".
%
% Input arguments
%
%     Parameter name values
%
%     'extent'         four element vector with geographical coordinates
%                      (WGS84) in the order [west east south north], or a
%                      GRIDobj, geopolyshape or mappolyshape. If empty
%                      (default), a GUI enables interactive selection (see
%                      roipicker). Extents that cross the 180 degree
%                      meridian are not supported.
%     'addmargin'      Expand the extent on all sides by a scalar value in
%                      degrees. Default is 0. The option applies to all
%                      types of extents. A point can be given as extent
%                      [lon lon lat lat] if addmargin is greater than 0.
%     'layer'          {'dtm'}: digital terrain model (bare earth)
%                      'dsm': digital surface model, which includes
%                             buildings and vegetation
%                      'dsm_percentile_5', 'dsm_percentile_50',
%                      'dsm_percentile_95': percentiles of the surface
%                             elevations within each cell
%                      'dsm_std': standard deviation of the surface
%                             elevations within each cell
%     'filename'       name of a geotiff to which the DEM is written. By
%                      default, no file is written.
%     'url'            address of the folder that contains the tiles. The
%                      default is version 1.1 of the data. A path to a local
%                      copy with the same folder structure works, too.
%     'verbose'        {true} or false. If true, then some information on
%                      the process is shown in the command window.
%
% Output arguments
%
%     DEM            Digital elevation model (GRIDobj, single) in a UTM
%                    coordinate system. Cells outside the extent are nan.
%
% Example
%
%     DEM = readgem15('extent',[10.5 10.7 51.7 51.9]);
%     imageschs(DEM)
%
%     % The area of another GRIDobj, with a margin of 0.01 degrees
%     DEM  = GRIDobj('srtm_bigtujunga30m_utm11.tif');
%     DEM2 = readgem15('extent',DEM,'addmargin',0.01);
%
% See also: GRIDobj, readopentopo, roipicker, GRIDobj/inpaintnans
%
% Reference: Batchu, V.V., Neumann, M., Li, T., Allen, B., Zhang, J., Van
%            Arsdale, C. (2026): GEM-15: Global surface and terrain
%            elevation models (15 meters) from sub-meter optical stereo
%            imagery. EarthArXiv (preprint). DOI: 10.31223/X55N75
%
% Author: Wolfgang Schwanghart (schwangh[at]uni-potsdam.de) 
%         Code drafted with Claude Opus 5.6 (Anthropic)
% Date: 26. December, 2026

arguments
    options.extent = []
    options.addmargin (1,1) {mustBeNumeric,mustBeFinite,...
        mustBeNonnegative} = 0
    options.layer {mustBeTextScalar,mustBeMember(options.layer,...
        {'dtm','dsm','dsm_percentile_5','dsm_percentile_50',...
         'dsm_percentile_95','dsm_std'})} = 'dtm'
    options.filename = ''
    options.url {mustBeTextScalar} = ['https://storage.googleapis.com/' ...
        'climate-and-sustainability/gem-15_v1.1.0']
    options.verbose (1,1) = true
end

if ~license('test','MAP_Toolbox')
    error('TopoToolbox:readgem15','readgem15 requires the Mapping Toolbox.')
end

layer = char(options.layer);

% Extent in geographic coordinates [west east south north]
ext = parseextent(options.extent,options.addmargin);
if isempty(ext)
    % The user has closed the GUI without choosing an extent
    DEM = [];
    return
end

% Outline of the extent. Edges are curved in projected coordinates
s      = linspace(0,1,100)';
o      = ones(size(s));
boxlon = [ext(1)+s*(ext(2)-ext(1)); ext(2)*o; ...
          ext(2)-s*(ext(2)-ext(1)); ext(1)*o];
boxlat = [ext(4)*o; ext(4)-s*(ext(4)-ext(3)); ...
          ext(3)*o; ext(3)+s*(ext(4)-ext(3))];

files  = tilepaths(ext,layer);
Z      = [];
nbytes = 0;

for r = 1:numel(files)

    file = [char(options.url) '/' files{r}];

    % Read header of the geotiff
    info = readheader(file);
    if isempty(info)
        warning('TopoToolbox:readgem15','Tile does not exist: %s',file)
        continue
    end
    crs   = projcrs(info.epsg);
    [x,y] = projfwd(crs,boxlat,boxlon);
    cs    = info.cs;

    if isempty(Z)
        % The first tile defines the output grid. Its cells are aligned
        % with those of the tile. x0 and y0 are the coordinates of the
        % upper left corner.
        epsg = info.epsg;
        CRS  = crs;
        CS   = cs;
        x0   = info.x0 + floor((min(x)-info.x0)/cs)*cs;
        y0   = info.y0 - floor((info.y0-max(y))/cs)*cs;
        siz  = [ceil((y0-min(y))/cs) ceil((max(x)-x0)/cs)];
        siz  = max(siz,1);
        Z    = nan(siz,'single');
        BW   = poly2mask((x-x0)/cs+0.5,(y0-y)/cs+0.5,siz(1),siz(2));
    end

    % Rows and columns of the tile that are required, including a small
    % margin for the interpolation
    rows = [floor((info.y0-max(y))/cs)-3  ceil((info.y0-min(y))/cs)+4];
    cols = [floor((min(x)-info.x0)/cs)-3  ceil((max(x)-info.x0)/cs)+4];
    rows = [max(rows(1),1) min(rows(2),info.height)];
    cols = [max(cols(1),1) min(cols(2),info.width)];
    if rows(1) >= rows(2) || cols(1) >= cols(2)
        continue
    end

    if options.verbose
        fprintf('readgem15: downloading from %s\n',file);
    end
    [Zt,nb] = readwindow(file,info,rows,cols,layer);
    nbytes  = nbytes + nb;

    % Upper left corner of the window
    xt = info.x0 + (cols(1)-1)*cs;
    yt = info.y0 - (rows(1)-1)*cs;

    % Offset between the grids in cells
    dc = (xt-x0)/CS;
    dr = (y0-yt)/CS;

    if info.epsg == epsg && cs == CS && ...
            abs(dc-round(dc)) < 1e-3 && abs(dr-round(dr)) < 1e-3
        % Same grid: no interpolation required
        dc = round(dc);
        dr = round(dr);
        r1 = max(1,1+dr):min(siz(1),size(Zt,1)+dr);
        c1 = max(1,1+dc):min(siz(2),size(Zt,2)+dc);
        A  = Z(r1,c1);
        B  = Zt(r1-dr,c1-dc);
        I  = isnan(A);
        A(I)     = B(I);
        Z(r1,c1) = A;
    else
        % Different grid. Process blocks of columns to limit memory usage
        for c = 1:500:siz(2)
            c1 = c:min(c+499,siz(2));
            A  = Z(:,c1);
            I  = find(isnan(A) & BW(:,c1));
            if isempty(I)
                continue
            end
            [rr,cc]   = ind2sub(size(A),I);
            [lat,lon] = projinv(CRS,x0+(cc+c1(1)-1.5)*CS,y0-(rr-0.5)*CS);
            [xq,yq]   = projfwd(crs,lat,lon);
            A(I)      = interp2(Zt,(xq-xt)/cs+0.5,(yt-yq)/cs+0.5,...
                                'linear',nan);
            Z(:,c1)   = A;
        end
    end
end

if isempty(Z)
    error('TopoToolbox:readgem15',...
        'There are no GEM-15 data for this extent.')
end

% Remove data outside the extent
Z(~BW) = nan;

% Create GRIDobj
R = maprefcells([x0 x0+siz(2)*CS],[y0-siz(1)*CS y0],siz,...
    'ColumnsStartFrom','north');
R.ProjectedCRS = CRS;
DEM = GRIDobj(Z,R);
DEM.name   = ['GEM15_' layer];
DEM.zunit  = 'm';
DEM.xyunit = 'm';

if options.verbose
    fprintf('readgem15: %.1f MB downloaded\n',nbytes/1e6);
end

if strlength(options.filename) > 0
    GRIDobj2geotiff(DEM,char(options.filename));
end
end

% -----------------------------------------------------------------------
function ext = parseextent(extent,margin)

%PARSEEXTENT Get extent in the order [west east south north]

if isempty(extent)
    ext = roipicker;
    if isempty(ext)
        return
    end
    % roipicker returns [minlat minlon maxlat maxlon]
    ext = ext([2 4 1 3]);
elseif isa(extent,'GRIDobj')
    ext = getextent(extent);
    if ~isGeographic(extent)
        ext = proj2geoextent(extent.georef.ProjectedCRS,ext);
    end
elseif isa(extent,'mappolyshape')
    [xlimits,ylimits] = bounds(extent);
    ext = proj2geoextent(extent.ProjectedCRS,...
        [min(xlimits) max(xlimits) min(ylimits) max(ylimits)]);
elseif isa(extent,'geopolyshape')
    [latlim,lonlim] = bounds(extent);
    ext = [min(lonlim) max(lonlim) min(latlim) max(latlim)];
elseif isnumeric(extent) && numel(extent) == 4
    ext = extent;
else
    error('TopoToolbox:readgem15','Unknown format of extent.')
end

ext = double(ext(:)');
if any(~isfinite(ext)) || ext(1) > ext(2) || ext(3) > ext(4) || ...
        ext(1) < -180 || ext(2) > 180 || ext(3) < -90 || ext(4) > 90
    error('TopoToolbox:readgem15',...
        ['The extent must be given in degrees, in the order\n' ...
         '[west east south north].'])
end

% Expand extent, but not beyond the valid range
ext = ext + [-1 1 -1 1]*double(margin);
ext = [max(ext(1),-180) min(ext(2),180) max(ext(3),-90) min(ext(4),90)];
if ext(1) >= ext(2) || ext(3) >= ext(4)
    error('TopoToolbox:readgem15',...
        'The extent is a line or point. Use addmargin to expand it.')
end
end

function ext = proj2geoextent(crs,ext)

%PROJ2GEOEXTENT Geographic extent that encloses a projected extent
%
% The outline has additional vertices because straight edges are curved in
% geographic coordinates.

s = linspace(0,1,101)';
o = ones(size(s));
x = ext(1) + s*(ext(2)-ext(1));
y = ext(3) + s*(ext(4)-ext(3));
[lat,lon] = projinv(crs,[x; x; ext(1)*o; ext(2)*o],...
                        [ext(3)*o; ext(4)*o; y; y]);
ext = [min(lon) max(lon) min(lat) max(lat)];
end

% -----------------------------------------------------------------------
function files = tilepaths(ext,layer)

%TILEPATHS Paths of the tiles that cover the extent
%
% The tile closest to the center comes first. Tiles are named by the
% longitude and latitude of their lower left corner, in folders of 10x10
% degrees named by latitude and longitude. "m" stands for minus, e.g.
% p40_p0/w6s45 or m10_m100/wm91sm1.

[lon,lat] = meshgrid(floor(ext(1)):ceil(ext(2))-1,...
                     floor(ext(3)):ceil(ext(4))-1);
d       = (lon+0.5-mean(ext(1:2))).^2 + (lat+0.5-mean(ext(3:4))).^2;
[~,ix]  = sort(d(:));
product = layer(1:3); % dtm or dsm

files = cell(numel(ix),1);
for r = 1:numel(ix)
    lo = lon(ix(r));
    la = lat(ix(r));
    files{r} = [num2label(floor(la/10)*10,'p') '_' ...
                num2label(floor(lo/10)*10,'p') ...
                '/w' num2label(lo,'') 's' num2label(la,'') ...
                '/' product '/zall/mosaic.tif'];
end
end

function str = num2label(x,plus)
if x < 0
    str = sprintf('m%d',-x);
else
    str = sprintf('%s%d',plus,x);
end
end

% -----------------------------------------------------------------------
function info = readheader(file)

%READHEADER Read the tags of the first image in a (Big)TIFF file
%
% In cloud-optimized geotiffs, the first image has the full resolution, and
% all tags are at the beginning of the file. Returns an empty array if the
% file does not exist.

head = getbytes(file,0,2^16);
if isempty(head)
    info = [];
    return
end

if ~isequal(char(head(1:2)),'II')
    error('TopoToolbox:readgem15','Not a little-endian TIFF file: %s',file)
end

switch u(head(3:4),'uint16')
    case 42 % classic TIFF
        big = false;
        ifd = u(head(5:8),'uint32');
        n   = u(readbytes(ifd,2),'uint16');
        pos = ifd + 2;
        len = 12;
    case 43 % BigTIFF
        big = true;
        ifd = u(head(9:16),'uint64');
        n   = u(readbytes(ifd,8),'uint64');
        pos = ifd + 8;
        len = 20;
    otherwise
        error('TopoToolbox:readgem15','Not a TIFF file: %s',file)
end

% Read all tags
T       = containers.Map('KeyType','double','ValueType','any');
entries = reshape(readbytes(pos,n*len),len,n)';
for r = 1:n
    e     = entries(r,:);
    tag   = u(e(1:2),'uint16');
    type  = u(e(3:4),'uint16');
    if big
        count = u(e(5:12),'uint64');
        value = e(13:20);
        off   = u(value,'uint64');
    else
        count = u(e(5:8),'uint32');
        value = e(9:12);
        off   = u(value,'uint32');
    end
    switch type
        case {1,2,7}
            cl = 'uint8';  nb = 1;
        case 3
            cl = 'uint16'; nb = 2;
        case 4
            cl = 'uint32'; nb = 4;
        case 12
            cl = 'double'; nb = 8;
        case {16,18}
            cl = 'uint64'; nb = 8;
        otherwise
            continue % not required
    end
    if count*nb > numel(value)
        value = readbytes(off,count*nb);
    end
    T(tag) = u(value(1:count*nb),cl);
end

% Properties of the image
info.width       = T(256);
info.height      = T(257);
info.bits        = T(258);
info.compression = tagor(259,1);
info.spp         = tagor(277,1);
info.planar      = tagor(284,1);
info.predictor   = tagor(317,1);
if ~isKey(T,322)
    error('TopoToolbox:readgem15','TIFF file is not tiled: %s',file)
end
info.tilewidth   = T(322);
info.tileheight  = T(323);
info.offsets     = T(324);
info.bytecounts  = T(325);
info.format      = tagor(339,1);

% Missing data value and names of the bands
info.nodata = nan;
if isKey(T,42113)
    info.nodata = str2double(strtrim(strrep(char(T(42113)),char(0),'')));
end
info.bandnames = {};
if isKey(T,42112)
    tok = regexp(char(T(42112)),...
        '<Item name="DESCRIPTION" sample="(\d+)"[^>]*>([^<]*)</Item>',...
        'tokens');
    for r = 1:numel(tok)
        info.bandnames{str2double(tok{r}{1})+1} = tok{r}{2};
    end
end

% Georeferencing: ModelPixelScale and ModelTiepoint
if ~isKey(T,33550) || ~isKey(T,33922)
    error('TopoToolbox:readgem15','Georeferencing is missing: %s',file)
end
scale = T(33550);
tie   = T(33922);
if abs(scale(1)-scale(2)) > 1e-6*scale(1)
    error('TopoToolbox:readgem15','Cells are not square: %s',file)
end
info.cs = scale(1);
info.x0 = tie(4) - tie(1)*scale(1);
info.y0 = tie(5) + tie(2)*scale(1);

% GeoKeyDirectory: EPSG code (key 3072) and raster type (key 1025)
keys = reshape(tagor(34735,zeros(1,0)),4,[])';
keys = keys(2:end,:);
if any(keys(:,1) == 1025 & keys(:,4) == 2)
    % PixelIsPoint: coordinates refer to the centers of the cells
    info.x0 = info.x0 - info.cs/2;
    info.y0 = info.y0 + info.cs/2;
end
info.epsg = keys(keys(:,1) == 3072,4);
if numel(info.epsg) ~= 1 || info.epsg == 32767
    error('TopoToolbox:readgem15',...
        'Cannot identify the coordinate reference system: %s',file)
end

    function b = readbytes(offset,num)
        % Bytes from the part of the file that is already in memory, or
        % from the server
        if offset + num <= numel(head)
            b = head(offset+(1:num));
        else
            b = getbytes(file,offset,num);
        end
    end

    function v = tagor(tag,default)
        if isKey(T,tag)
            v = T(tag);
        else
            v = default;
        end
    end
end

function v = u(b,cl)
% Convert bytes to numbers. Offsets are far below flintmax
if strcmp(cl,'uint8')
    v = double(b);
else
    v = double(typecast(uint8(b),cl));
end
end

% -----------------------------------------------------------------------
function [Z,nbytes] = readwindow(file,info,rows,cols,layer)

%READWINDOW Read a window of a band of a remote tiled TIFF file
%
% The function downloads the compressed blocks that cover the window and
% writes them without decoding to a small temporary TIFF file, which
% is then read by MATLAB's interface to libtiff.

% Identify band
band = find(strcmp(info.bandnames,layer),1);
if isempty(band)
    % Bands are not named
    band = find(strcmp({'dsm','dsm_percentile_5','dsm_percentile_50',...
        'dsm_percentile_95','dsm_std'},layer));
    if isempty(band)
        band = 1; % dtm
    end
end
if band > info.spp
    error('TopoToolbox:readgem15','Layer %s not found in %s',layer,file)
end

% Blocks that cover the window
tw = info.tilewidth;
th = info.tileheight;
br = floor((rows(1)-1)/th):floor((rows(2)-1)/th);
bc = floor((cols(1)-1)/tw):floor((cols(2)-1)/tw);
[BC,BR] = ndgrid(bc,br); % blocks are in row-major order
nx = ceil(info.width/tw);
ny = ceil(info.height/th);
ix = BR(:)*nx + BC(:) + 1;

if info.planar == 2 && info.spp > 1
    % Bands are stored separately
    ix   = ix + (band-1)*nx*ny;
    spp  = 1;
    band = 1;
else
    spp  = info.spp;
end

offsets = reshape(info.offsets(ix),1,[]);
counts  = reshape(info.bytecounts(ix),1,[]);
nbytes  = 0;

sizblocks = [numel(br)*th numel(bc)*tw];
hasdata   = counts > 0;

if ~any(hasdata)
    Z = nan(sizblocks,'single');
else
    tmpfile = [tempname '.tif'];
    fid     = fopen(tmpfile,'w','ieee-le');
    if fid < 0
        error('TopoToolbox:readgem15','Cannot write temporary file.')
    end
    cleanup = onCleanup(@() deletefile(tmpfile));

    % The header will be written when the offsets are known
    lheader = writeheader(fid,info,spp,sizblocks,offsets*0,counts);
    pos     = lheader;
    new     = zeros(size(offsets));

    % Download blocks. Neighboring blocks in the file are downloaded
    % together with requests of up to 32 MB
    todo = find(hasdata);
    [~,order] = sort(offsets(todo));
    todo = todo(order);
    k    = 1;
    try
        while k <= numel(todo)
            first = offsets(todo(k));
            last  = first + counts(todo(k));
            m     = k;
            while m < numel(todo) && ...
                    offsets(todo(m+1)) - last <= 1024 && ...
                    offsets(todo(m+1)) + counts(todo(m+1)) - first <= 2^25
                m    = m+1;
                last = max(last,offsets(todo(m)) + counts(todo(m)));
            end
            b = getbytes(file,first,last-first);
            if numel(b) ~= last-first
                error('TopoToolbox:readgem15',...
                    'Incomplete download: %s',file)
            end
            nbytes = nbytes + numel(b);
            for q = todo(k:m)
                new(q) = pos;
                fwrite(fid,b(offsets(q)-first+(1:counts(q))),'uint8');
                pos = pos + counts(q);
                if mod(pos,2) == 1
                    % Offsets must be even
                    fwrite(fid,0,'uint8');
                    pos = pos + 1;
                end
            end
            k = m+1;
        end
        % Blocks without data refer to any other block and are set to nan
        % below
        new(~hasdata)    = new(todo(1));
        counts(~hasdata) = counts(todo(1));
        frewind(fid);
        writeheader(fid,info,spp,sizblocks,new,counts);
        fclose(fid);
    catch ME
        fclose(fid);
        rethrow(ME)
    end

    t = Tiff(tmpfile,'r');
    Z = read(t);
    close(t);
    Z = single(Z(:,:,band));

    for q = find(~hasdata)
        rr = (BR(q)-br(1))*th + (1:th);
        cc = (BC(q)-bc(1))*tw + (1:tw);
        Z(rr,cc) = nan;
    end
end

if ~isnan(info.nodata)
    Z(Z == single(info.nodata)) = nan;
end

% Extract window
Z = Z((rows(1):rows(2)) - br(1)*th,(cols(1):cols(2)) - bc(1)*tw);
end

function deletefile(file)
if exist(file,'file')
    delete(file)
end
end

% -----------------------------------------------------------------------
function len = writeheader(fid,info,spp,siz,offsets,counts)

%WRITEHEADER Write header of a tiled TIFF file. Returns length in bytes

% Tag, type (3: uint16, 4: uint32) and values
tags = {256,4,siz(2); ...
        257,4,siz(1); ...
        258,3,repmat(info.bits(1),1,spp); ...
        259,3,info.compression; ...
        262,3,1; ...
        277,3,spp; ...
        284,3,1; ...
        317,3,info.predictor; ...
        322,4,info.tilewidth; ...
        323,4,info.tileheight; ...
        324,4,offsets; ...
        325,4,counts; ...
        338,3,zeros(1,spp-1); ...
        339,3,repmat(info.format(1),1,spp)};
if spp == 1
    tags(13,:) = []; % ExtraSamples
end
if info.predictor == 1
    tags(8,:)  = [];
end

n   = size(tags,1);
pos = 8 + 2 + n*12 + 4; % values that do not fit in the tags follow here
len = pos;
for r = 1:n
    nb = numel(tags{r,3})*(2*tags{r,2}-4);
    if nb > 4
        len = len + nb;
    end
end

if any(offsets + counts > intmax('uint32'))
    error('TopoToolbox:readgem15','The extent is too large.')
end

classes = {'','','uint16','uint32'};
fwrite(fid,'II','uint8');
fwrite(fid,42,'uint16');
fwrite(fid,8,'uint32');
fwrite(fid,n,'uint16');
for r = 1:n
    cl  = classes{tags{r,2}};
    val = tags{r,3};
    nb  = numel(val)*(2*tags{r,2}-4);
    fwrite(fid,[tags{r,1} tags{r,2}],'uint16');
    fwrite(fid,numel(val),'uint32');
    if nb <= 4
        fwrite(fid,val,cl);
        fwrite(fid,zeros(1,4-nb),'uint8');
    else
        fwrite(fid,pos,'uint32');
        pos = pos + nb;
    end
end
fwrite(fid,0,'uint32');
for r = 1:n
    if numel(tags{r,3})*(2*tags{r,2}-4) > 4
        fwrite(fid,tags{r,3},classes{tags{r,2}});
    end
end
end

% -----------------------------------------------------------------------
function b = getbytes(file,offset,n)

%GETBYTES Read n bytes from a remote or local file, starting at offset
%
% Returns fewer bytes if the file ends before, and an empty array if the
% file does not exist.

b = zeros(1,0,'uint8');

if isempty(regexp(file,'^https?://','once'))
    fid = fopen(file,'r');
    if fid < 0
        return
    end
    fseek(fid,offset,'bof');
    b = fread(fid,[1 n],'*uint8');
    fclose(fid);
    return
end

% webread would try to convert the response to an image. Hence, the lower
% level HTTP interface is used here.
range   = matlab.net.http.HeaderField('Range',...
    sprintf('bytes=%.0f-%.0f',offset,offset+n-1));
request = matlab.net.http.RequestMessage('GET',range);
httpopt = matlab.net.http.HTTPOptions('ConvertResponse',false,'SavePayload',true,...
    'ConnectTimeout',30,'ResponseTimeout',60,'DataTimeout',60);

ntries = 3;
for k = 1:ntries
    try
        response = send(request,matlab.net.URI(file),httpopt);
    catch ME
        if k == ntries
            error('TopoToolbox:readgem15',...
                'Cannot connect to the server: %s',ME.message)
        end
        pause(k)
        continue
    end
    switch response.StatusCode
        case matlab.net.http.StatusCode.PartialContent
            b = response.Body.Payload;
            if isempty(b)
                b = response.Body.Data;
            end
            b = reshape(uint8(b),1,[]);
            return
        case matlab.net.http.StatusCode.NotFound
            return
        otherwise
            if k == ntries
                error('TopoToolbox:readgem15',...
                    'Download failed with HTTP status %s: %s',...
                    string(response.StatusCode),file)
            end
            pause(k)
    end
end
end
