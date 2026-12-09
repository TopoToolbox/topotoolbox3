function [FORMS,PATTERNS] = geomorphons(DEM,lookup,options)
%GEOMORPHONS Classify landforms using line-of-sight-based geomorphons
%
% Syntax
%
%     FORMS = geomorphons(DEM)
%     FORMS = geomorphons(DEM,lookup)
%     [FORMS,PATTERNS] = geomorphons(DEM,lookup,'skip',skip,'flat',flat)
%     FORMS = geomorphons(DEM,lookup,'comparison','original')
%
% Description
%
%     Classify the terrain around each cell from its line of sight in eight
%     directions. The default angle comparison follows GRASS r.geomorphon
%     (anglev1); the original comparison of Jasiewicz and Stepinski (2013)
%     is also available. Other details, including distance, edge and missing
%     data handling, differ from GRASS, so results need not be identical.
%     Lookup and skip are Euclidean distances in map units: cell centers at
%     distances greater than skip and strictly less than lookup are
%     included. GRASS calls the lookup distance the search radius.
%
%     The line of sight is truncated at the grid edge or the first nonfinite DEM
%     cell in each direction, including within the skipped distance. A cell
%     is classified only if at least one sampled cell is available in every
%     direction; otherwise its output is NaN. Thus classifications near
%     edges and missing data may use shorter lines of sight.
%
% Input arguments
%
%     DEM       GRIDobj
%     lookup    lookup distance in map units (default: 10 cells).
%               Must extend beyond at least one diagonal neighbor.
%
% Parameter name/value pairs
%
%     'skip'    inner exclusion distance in map units (default: 0). At
%               least one diagonal cell must remain within lookup distance.
%     'flat'    flatness threshold in degrees, from 0 to less than 90
%               (default: 1).
%     'comparison'  'grass' (default) or 'original'. For 'grass', a
%               direction is flat if both absolute angles are at or below
%               the threshold or their magnitudes are equal (including when
%               there is only one sampled cell); otherwise the larger
%               absolute angle determines its sign. For 'original' (like in the paper),
%               the sum of the maximum and minimum signed elevation angles
%               is compared with the threshold. 
%
% Output arguments
%
%     FORMS     GRIDobj with classes 1 flat, 2 peak, 3 ridge, 4 shoulder,
%               5 spur, 6 slope, 7 hollow, 8 footslope, 9 valley, 10 pit
%     PATTERNS  optional GRIDobj of rotation- and reflection-invariant
%               ternary codes (0 to 6560). The lowest base-3 code among
%               all rotations and reflections is used, with digits 0, 1,
%               and 2 representing lower, flat, and higher respectively.
%
% Example
%
%     DEM = GRIDobj('srtm_bigtujunga30m_utm11.tif');
%     F = geomorphons(DEM,500,'flat',1);
%     imagesc(F)
%
% Reference
%
%     Jasiewicz, J. and Stepinski, T. F. (2013). Geomorphons - a pattern
%     recognition approach to classification and mapping of landforms.
%     Geomorphology 182, 147-156. doi:10.1016/j.geomorph.2012.11.005

arguments
    DEM GRIDobj
    lookup {mustBeNumeric,mustBeReal,mustBeFinite} = []
    options.skip (1,1) {mustBeNumeric,mustBeReal,mustBeFinite,mustBeNonnegative} = 0
    options.flat (1,1) {mustBeNumeric,mustBeReal,mustBeFinite,mustBeNonnegative,mustBeLessThan(options.flat,90)} = 1
    options.comparison {mustBeTextScalar} = 'grass'
end

if isempty(lookup)
    lookup = 10*DEM.cellsize;
end
validateattributes(lookup,{'numeric'},{'real','scalar','finite','positive'},'GRIDobj/geomorphons','lookup');
comparison = validatestring(options.comparison,{'grass','original'},'GRIDobj/geomorphons','comparison');

cs = DEM.cellsize;
validateattributes(cs,{'numeric'},{'real','scalar','finite','positive'},'GRIDobj/geomorphons','cellsize');
if isa(DEM.georef,'map.rasterref.GeographicCellsReference') || ...
        isa(DEM.georef,'map.rasterref.GeographicPostingsReference') || isGeographic(DEM)
    error('TopoToolbox:geomorphons:GeographicCoordinates', ...
        'Project the DEM to a planar coordinate system before calculating geomorphons.');
end
lookup = double(lookup);
skip = double(options.skip);
diagonal = sqrt(2)*double(cs);
diagonalSteps = floor(lookup/diagonal);
if diagonalSteps*diagonal >= lookup
    diagonalSteps = diagonalSteps-1;
end
if diagonalSteps < 1 || skip >= diagonalSteps*diagonal
    error('TopoToolbox:geomorphons:InvalidDistances', ...
        'Lookup and skip distances must include at least one diagonal cell.');
end

z = double(DEM.Z);
[nr,nc] = size(z);
valid = isfinite(z);
negative = zeros(nr,nc);
positive = zeros(nr,nc);
if nargout > 1
    code = zeros(nr,nc);
    reverseCode = zeros(nr,nc);
end
directions = [-1 0; -1 1; 0 1; 1 1; 1 0; 1 -1; 0 -1; -1 -1];
threshold = options.flat*pi/180;

for d = 1:8
    dr = directions(d,1);
    dc = directions(d,2);
    step = hypot(dr,dc)*double(cs);
    maxSteps = min(floor(lookup/step),max(nr,nc)-1);
    if maxSteps*step >= lookup
        maxSteps = maxSteps-1;
    end
    active = isfinite(z);
    high = -inf(nr,nc);
    low = inf(nr,nc);
    for k = 1:maxSteps
        rows = max(1,1-k*dr):min(nr,nr-k*dr);
        cols = max(1,1-k*dc):min(nc,nc-k*dc);
        if isempty(rows) || isempty(cols)
            break
        end
        reachable = false(nr,nc);
        reachable(rows,cols) = active(rows,cols) & ...
            isfinite(z(rows+k*dr,cols+k*dc));
        active = reachable;
        if k*step <= skip
            continue
        end
        angle = atan2(z(rows+k*dr,cols+k*dc)-z(rows,cols),k*step);
        angle(~active(rows,cols)) = NaN;
        h = high(rows,cols);
        l = low(rows,cols);
        mask = active(rows,cols);
        h(mask) = max(h(mask),angle(mask));
        l(mask) = min(l(mask),angle(mask));
        high(rows,cols) = h;
        low(rows,cols) = l;
    end
    seen = isfinite(high) & isfinite(low);
    valid = valid & seen;
    if strcmp(comparison,'grass')
        nonflat = max(abs(high),abs(low)) > threshold;
        higher = seen & nonflat & abs(high) > abs(low);
        lower = seen & nonflat & abs(low) > abs(high);
    else
        difference = high + low;
        higher = seen & difference > threshold;
        lower = seen & difference < -threshold;
    end
    positive = positive + higher;
    negative = negative + lower;
    if nargout > 1
        digit = 1 + double(higher) - double(lower);
        code = code + digit*3^(d-1);
        reverseCode = reverseCode + digit*3^(8-d);
    end
end

% Rows count lower directions and columns count higher directions.
formsLookup = [1 1 1 8 8 9 9 9 10;
          1 1 8 8 8 9 9 9 0;
          1 4 6 6 7 7 9 0 0;
          4 4 6 6 6 7 0 0 0;
          4 4 5 6 6 0 0 0 0;
          3 3 5 5 0 0 0 0 0;
          3 3 3 0 0 0 0 0 0;
          3 3 0 0 0 0 0 0 0;
          2 0 0 0 0 0 0 0 0];
forms = formsLookup(sub2ind([9 9],negative+1,positive+1));
forms(~valid) = NaN;
FORMS = DEM;
FORMS.Z = forms;
FORMS.name = 'geomorphon landforms';
FORMS.zunit = '';

if nargout > 1
    canonical = min(code,reverseCode);
    for k = 1:7
        code = 3*mod(code,3^7) + floor(code/3^7);
        reverseCode = 3*mod(reverseCode,3^7) + floor(reverseCode/3^7);
        canonical = min(canonical,min(code,reverseCode));
    end
    canonical(~valid) = NaN;
    PATTERNS = DEM;
    PATTERNS.Z = canonical;
    PATTERNS.name = 'geomorphon patterns';
    PATTERNS.zunit = '';
end
end
