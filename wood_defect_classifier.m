%% ============================
% SYSTEM KLASYFIKACJI DEFEKTÓW DREWNA - MULTILABEL
% Wykorzystuje klasyczne metody przetwarzania obrazów
% Binary Relevance approach - osobny klasyfikator dla każdej klasy
% ============================

clear all; close all; clc;

%% ============================
% ŚCIEŻKI DO DANYCH
% ============================

img_dir = './dataset/img/';
ann_dir = './dataset/ann/';

%% ============================
% WCZYTANIE WSZYSTKICH ADNOTACJI I EKSTRAKCJA CECH
% ============================

fprintf('📂 Wczytywanie adnotacji i ekstrakcja cech...\n');

% Lista plików JSON
ann_files = dir(fullfile(ann_dir, '*.json'));

% Struktury do przechowywania danych PER OBRAZ (multilabel)
image_features = {};      % cechy dla każdego obrazu
image_labels_knot = [];   % etykieta binarna: czy jest sęk
image_labels_crack = [];  % etykieta binarna: czy jest pęknięcie
image_labels_resin = [];  % etykieta binarna: czy jest żywica
image_filenames = {};

% Mapowanie klas na kategorie
knot_classes = {'Death_knot', 'death_knot', 'Death_know', 'knot_with_crack', 'Live_knot', 'live_knot'};
crack_classes = {'crack', 'Crack', 'knot_with_crack'};
resin_classes = {'resin', 'Resin'};

% Także zbieramy cechy per-region dla analizy
all_region_features = [];
all_region_labels = {};
all_region_filenames = {};

fprintf('Przetwarzanie %d plików...\n', length(ann_files));

for i = 1:length(ann_files)
    % Wczytaj JSON
    json_path = fullfile(ann_dir, ann_files(i).name);
    json_text = fileread(json_path);
    ann_data = jsondecode(json_text);
    
    % Nazwa pliku obrazu
    img_name = strrep(ann_files(i).name, '.json', '');
    img_path = fullfile(img_dir, img_name);
    
    % Sprawdź czy obraz istnieje
    if ~isfile(img_path)
        continue;
    end
    
    % Wczytaj obraz
    img = imread(img_path);
    gray = rgb2gray(img);
    hsv = rgb2hsv(img);
    
    % Inicjalizuj etykiety dla tego obrazu
    has_knot = false;
    has_crack = false;
    has_resin = false;
    
    % Cechy wszystkich regionów w tym obrazie
    img_region_features = [];
    
    % Przetwarzaj każdy obiekt w adnotacji
    if isfield(ann_data, 'objects') && ~isempty(ann_data.objects)
        objects = ann_data.objects;
        
        if ~iscell(objects)
            objects = num2cell(objects);
        end
        
        for j = 1:length(objects)
            obj = objects{j};
            
            % Sprawdź czy to rectangle (bounding box)
            if ~isfield(obj, 'geometryType') || ~strcmp(obj.geometryType, 'rectangle')
                continue;
            end
            
            % Pobierz klasę
            class_title = obj.classTitle;
            
            % Określ kategorie (może być wiele!)
            is_knot = any(strcmpi(class_title, knot_classes));
            is_crack = any(strcmpi(class_title, crack_classes));
            is_resin = any(strcmpi(class_title, resin_classes));
            
            if ~is_knot && ~is_crack && ~is_resin
                continue;
            end
            
            % Aktualizuj etykiety obrazu
            if is_knot, has_knot = true; end
            if is_crack, has_crack = true; end
            if is_resin, has_resin = true; end
            
            % Pobierz bounding box
            points = obj.points.exterior;
            if iscell(points)
                x1 = points{1}(1); y1 = points{1}(2);
                x2 = points{2}(1); y2 = points{2}(2);
            else
                x1 = points(1,1); y1 = points(1,2);
                x2 = points(2,1); y2 = points(2,2);
            end
            
            % Upewnij się że współrzędne są prawidłowe
            x1 = max(1, min(x1, x2));
            y1 = max(1, min(y1, y2));
            x2 = min(size(img, 2), max(points(1,1), points(2,1)));
            y2 = min(size(img, 1), max(points(1,2), points(2,2)));
            
            % Pomijaj zbyt małe regiony
            if (x2 - x1) < 5 || (y2 - y1) < 5
                continue;
            end
            
            % Wyodrębnij ROI
            roi_gray = gray(y1:y2, x1:x2);
            roi_rgb = img(y1:y2, x1:x2, :);
            roi_hsv = hsv(y1:y2, x1:x2, :);
            
            % Ekstrahuj cechy
            features = extract_features(roi_gray, roi_rgb, roi_hsv);
            
            % Zapisz cechy regionu
            img_region_features = [img_region_features; features];
            
            % Określ główną klasę dla regionu (dla per-region klasyfikacji)
            if is_knot && ~is_crack
                region_label = 'knot';
            elseif is_crack && ~is_knot
                region_label = 'crack';
            elseif is_resin
                region_label = 'resin';
            elseif is_knot && is_crack
                % knot_with_crack - zapisz jako oba
                all_region_features = [all_region_features; features];
                all_region_labels = [all_region_labels; {'knot'}];
                all_region_filenames = [all_region_filenames; {img_name}];
                region_label = 'crack';
            else
                continue;
            end
            
            all_region_features = [all_region_features; features];
            all_region_labels = [all_region_labels; {region_label}];
            all_region_filenames = [all_region_filenames; {img_name}];
        end
    end
    
    % Jeśli znaleziono jakiekolwiek regiony, zapisz cechy obrazu
    if ~isempty(img_region_features)
        % Agreguj cechy regionów w cechy obrazu (mean, max, std)
        img_feat_mean = mean(img_region_features, 1);
        img_feat_max = max(img_region_features, [], 1);
        img_feat_std = std(img_region_features, 0, 1);
        if size(img_region_features, 1) == 1
            img_feat_std = zeros(1, size(img_region_features, 2));
        end
        
        aggregated_features = [img_feat_mean, img_feat_max, img_feat_std];
        
        image_features{end+1} = aggregated_features;
        image_labels_knot = [image_labels_knot; has_knot];
        image_labels_crack = [image_labels_crack; has_crack];
        image_labels_resin = [image_labels_resin; has_resin];
        image_filenames{end+1} = img_name;
    end
    
    % Progress
    if mod(i, 20) == 0
        fprintf('  Przetworzono %d/%d plików...\n', i, length(ann_files));
    end
end

fprintf('✅ Przetworzono %d obrazów, %d regionów\n', length(image_features), size(all_region_features, 1));

%% ============================
% PODSUMOWANIE DANYCH
% ============================

fprintf('\n📊 Rozkład klas (per obraz - multilabel):\n');
fprintf('  Obrazy z sękami (knot): %d\n', sum(image_labels_knot));
fprintf('  Obrazy z pęknięciami (crack): %d\n', sum(image_labels_crack));
fprintf('  Obrazy z żywicą (resin): %d\n', sum(image_labels_resin));

fprintf('\n📊 Rozkład klas (per region):\n');
unique_labels = unique(all_region_labels);
for k = 1:length(unique_labels)
    count = sum(strcmp(all_region_labels, unique_labels{k}));
    fprintf('  %s: %d\n', unique_labels{k}, count);
end

%% ============================
% PRZYGOTOWANIE DANYCH DO TRENINGU - PER REGION
% ============================

fprintf('\n🔧 Przygotowanie danych per-region...\n');

% Konwersja etykiet na categorical
labels_cat = categorical(all_region_labels);

% Normalizacja cech - zapisujemy parametry!
feature_mean = mean(all_region_features, 1);
feature_std = std(all_region_features, 0, 1);
feature_std(feature_std == 0) = 1; % unikamy dzielenia przez 0

features_norm = (all_region_features - feature_mean) ./ feature_std;

% Podział na zbiór treningowy i testowy (80/20)
rng(42);
cv = cvpartition(labels_cat, 'HoldOut', 0.2);

X_train = features_norm(cv.training, :);
y_train = labels_cat(cv.training);
X_test = features_norm(cv.test, :);
y_test = labels_cat(cv.test);

fprintf('📈 Zbiór treningowy: %d próbek\n', size(X_train, 1));
fprintf('📈 Zbiór testowy: %d próbek\n', size(X_test, 1));

%% ============================
% TRENING KLASYFIKATORA MULTICLASS (per region)
% Z lepszymi wagami dla rozróżnienia knot vs crack
% ============================

fprintf('\n🔧 Trening klasyfikatora per-region...\n');

% Oblicz wagi klas (inverse frequency)
class_names = categories(labels_cat);
class_counts = countcats(y_train);
class_weights = max(class_counts) ./ class_counts;

% SVM z wagami klas
fprintf('  Training SVM with class weights...\n');
t = templateSVM('KernelFunction', 'rbf', 'Standardize', true, 'BoxConstraint', 10);
svm_model = fitcecoc(X_train, y_train, 'Learners', t, 'Weights', get_sample_weights(y_train, class_weights, class_names));

y_pred_svm = predict(svm_model, X_test);
acc_svm = sum(y_pred_svm == y_test) / length(y_test) * 100;
fprintf('  SVM Accuracy: %.2f%%\n', acc_svm);

% Random Forest z większą liczbą drzew
fprintf('  Training Random Forest...\n');
rf_model = fitcensemble(X_train, y_train, 'Method', 'Bag', 'NumLearningCycles', 200, ...
                        'Learners', templateTree('MinLeafSize', 5));
y_pred_rf = predict(rf_model, X_test);
acc_rf = sum(y_pred_rf == y_test) / length(y_test) * 100;
fprintf('  Random Forest Accuracy: %.2f%%\n', acc_rf);

%% ============================
% TRENING KLASYFIKATORÓW BINARNYCH (Binary Relevance - Multilabel)
% ============================

fprintf('\n🔧 Trening klasyfikatorów binarnych (multilabel)...\n');

% Przygotuj dane per-image
X_image = cell2mat(image_features');
X_image_norm = (X_image - mean(X_image, 1)) ./ (std(X_image, 0, 1) + eps);

% Podział na train/test
n_images = size(X_image, 1);
idx_perm = randperm(n_images);
n_train = round(0.8 * n_images);

train_idx = idx_perm(1:n_train);
test_idx = idx_perm(n_train+1:end);

X_img_train = X_image_norm(train_idx, :);
X_img_test = X_image_norm(test_idx, :);

y_knot_train = image_labels_knot(train_idx);
y_knot_test = image_labels_knot(test_idx);
y_crack_train = image_labels_crack(train_idx);
y_crack_test = image_labels_crack(test_idx);
y_resin_train = image_labels_resin(train_idx);
y_resin_test = image_labels_resin(test_idx);

% Klasyfikator binarny dla KNOT
fprintf('  Training KNOT classifier...\n');
knot_model = fitcsvm(X_img_train, y_knot_train, 'KernelFunction', 'rbf', ...
                     'Standardize', true, 'BoxConstraint', 10, ...
                     'ClassNames', [false, true]);
y_pred_knot = predict(knot_model, X_img_test);
acc_knot = sum(y_pred_knot == y_knot_test) / length(y_knot_test) * 100;
fprintf('    KNOT Accuracy: %.2f%%\n', acc_knot);

% Klasyfikator binarny dla CRACK
fprintf('  Training CRACK classifier...\n');
crack_model = fitcsvm(X_img_train, y_crack_train, 'KernelFunction', 'rbf', ...
                      'Standardize', true, 'BoxConstraint', 10, ...
                      'ClassNames', [false, true]);
y_pred_crack = predict(crack_model, X_img_test);
acc_crack = sum(y_pred_crack == y_crack_test) / length(y_crack_test) * 100;
fprintf('    CRACK Accuracy: %.2f%%\n', acc_crack);

% Klasyfikator binarny dla RESIN
fprintf('  Training RESIN classifier...\n');
if sum(y_resin_train) > 0 && sum(~y_resin_train) > 0
    resin_model = fitcsvm(X_img_train, y_resin_train, 'KernelFunction', 'rbf', ...
                          'Standardize', true, 'BoxConstraint', 10, ...
                          'ClassNames', [false, true]);
    y_pred_resin = predict(resin_model, X_img_test);
    acc_resin = sum(y_pred_resin == y_resin_test) / length(y_resin_test) * 100;
    fprintf('    RESIN Accuracy: %.2f%%\n', acc_resin);
else
    resin_model = [];
    fprintf('    RESIN: Brak wystarczających danych\n');
end

%% ============================
% EWALUACJA PER-REGION (z macierzą pomyłek)
% ============================

fprintf('\n📋 Macierz pomyłek (per-region, RF):\n');
C = confusionmat(y_test, y_pred_rf);
disp(array2table(C, 'VariableNames', cellstr(class_names), 'RowNames', cellstr(class_names)));

% Metryki per klasa
fprintf('\n📊 Metryki per klasa (per-region):\n');
fprintf('%-10s %-10s %-10s %-10s\n', 'Klasa', 'Precision', 'Recall', 'F1-Score');
fprintf('%s\n', repmat('-', 1, 45));

for k = 1:length(class_names)
    tp = C(k, k);
    fp = sum(C(:, k)) - tp;
    fn = sum(C(k, :)) - tp;
    
    precision = tp / (tp + fp + eps);
    recall = tp / (tp + fn + eps);
    f1 = 2 * precision * recall / (precision + recall + eps);
    
    fprintf('%-10s %-10.3f %-10.3f %-10.3f\n', class_names{k}, precision, recall, f1);
end

%% ============================
% WIZUALIZACJA
% ============================

figure('Position', [100, 100, 1200, 400]);

subplot(1, 2, 1);
confusionchart(y_test, y_pred_rf);
title('Macierz pomyłek - Per Region (Random Forest)');

subplot(1, 2, 2);
bar([acc_svm, acc_rf]);
set(gca, 'XTickLabel', {'SVM', 'Random Forest'});
ylabel('Accuracy (%)');
title('Porównanie klasyfikatorów per-region');
ylim([0, 100]);

%% ============================
% CROSS-VALIDATION
% ============================

fprintf('\n🔄 Cross-validation (5-fold) per-region...\n');
cv_rf = crossval(rf_model, 'KFold', 5);
cv_acc_rf = (1 - kfoldLoss(cv_rf)) * 100;
fprintf('  Random Forest CV Accuracy: %.2f%%\n', cv_acc_rf);

%% ============================
% ZAPISANIE MODELI
% ============================

fprintf('\n💾 Zapisywanie modeli...\n');

% Wybierz najlepszy model per-region
if acc_rf >= acc_svm
    best_region_model = rf_model;
    best_region_name = 'Random Forest';
else
    best_region_model = svm_model;
    best_region_name = 'SVM';
end

% Zapisz wszystkie modele
save('trained_classifier.mat', ...
     'best_region_model', 'best_region_name', ...
     'knot_model', 'crack_model', 'resin_model', ...
     'feature_mean', 'feature_std', ...
     'class_names');

save('extracted_features.mat', ...
     'all_region_features', 'all_region_labels', 'all_region_filenames', ...
     'image_features', 'image_labels_knot', 'image_labels_crack', 'image_labels_resin', 'image_filenames');

fprintf('✅ Zapisano modele do trained_classifier.mat\n');
fprintf('✅ Zapisano cechy do extracted_features.mat\n');

%% ============================
% FUNKCJA POMOCNICZA - WAGI PRÓBEK
% ============================

function weights = get_sample_weights(labels, class_weights, class_names)
    weights = zeros(length(labels), 1);
    for i = 1:length(class_names)
        idx = labels == class_names{i};
        weights(idx) = class_weights(i);
    end
end

%% ============================
% FUNKCJA EKSTRAKCJI CECH - ROZSZERZONA
% ============================

function features = extract_features(roi_gray, roi_rgb, roi_hsv)
    features = [];
    
    [h, w] = size(roi_gray);
    area = h * w;
    aspect_ratio = w / max(h, 1);
    
    % WAŻNE: aspect ratio w obie strony (dla pęknięć pionowych i poziomych)
    aspect_ratio_inv = h / max(w, 1);
    aspect_ratio_max = max(aspect_ratio, aspect_ratio_inv);
    
    features = [features, area, aspect_ratio, aspect_ratio_inv, aspect_ratio_max];
    
    % ============================
    % CECHY INTENSYWNOŚCI (SKALA SZAROŚCI)
    % ============================
    
    gray_vec = double(roi_gray(:));
    
    mean_intensity = mean(gray_vec);
    std_intensity = std(gray_vec);
    min_intensity = min(gray_vec);
    max_intensity = max(gray_vec);
    range_intensity = max_intensity - min_intensity;
    median_intensity = median(gray_vec);
    
    p10 = prctile(gray_vec, 10);
    p25 = prctile(gray_vec, 25);
    p75 = prctile(gray_vec, 75);
    p90 = prctile(gray_vec, 90);
    iqr_intensity = p75 - p25;
    
    skewness_val = skewness(gray_vec);
    kurtosis_val = kurtosis(gray_vec);
    
    % Coefficient of variation
    cv_intensity = std_intensity / (mean_intensity + eps);
    
    features = [features, mean_intensity, std_intensity, min_intensity, max_intensity, ...
                range_intensity, median_intensity, p10, p25, p75, p90, iqr_intensity, ...
                skewness_val, kurtosis_val, cv_intensity];
    
    % ============================
    % CECHY KOLORU (HSV)
    % ============================
    
    H = roi_hsv(:,:,1);
    S = roi_hsv(:,:,2);
    V = roi_hsv(:,:,3);
    
    mean_H = mean(H(:));
    std_H = std(H(:));
    mean_S = mean(S(:));
    std_S = std(S(:));
    mean_V = mean(V(:));
    std_V = std(V(:));
    
    % Histogram Hue (dla wykrywania charakterystycznych kolorów żywicy)
    [h_hist, ~] = histcounts(H(:), 8, 'Normalization', 'probability');
    h_entropy = -sum(h_hist(h_hist > 0) .* log2(h_hist(h_hist > 0) + eps));
    
    features = [features, mean_H, std_H, mean_S, std_S, mean_V, std_V, h_entropy];
    
    % ============================
    % CECHY KOLORU (RGB)
    % ============================
    
    R = double(roi_rgb(:,:,1));
    G = double(roi_rgb(:,:,2));
    B = double(roi_rgb(:,:,3));
    
    mean_R = mean(R(:));
    mean_G = mean(G(:));
    mean_B = mean(B(:));
    std_R = std(R(:));
    std_G = std(G(:));
    std_B = std(B(:));
    
    rg_ratio = mean_R / max(mean_G, 1);
    rb_ratio = mean_R / max(mean_B, 1);
    gb_ratio = mean_G / max(mean_B, 1);
    
    % Różnice kanałów
    rg_diff = mean_R - mean_G;
    rb_diff = mean_R - mean_B;
    
    features = [features, mean_R, mean_G, mean_B, std_R, std_G, std_B, ...
                rg_ratio, rb_ratio, gb_ratio, rg_diff, rb_diff];
    
    % ============================
    % CECHY TEKSTURY (GLCM)
    % ============================
    
    roi_norm = uint8(255 * mat2gray(roi_gray));
    
    if h > 2 && w > 2
        try
            glcm = graycomatrix(roi_norm, 'Offset', [0 1; -1 1; -1 0; -1 -1], ...
                                'NumLevels', 8, 'Symmetric', true);
            stats = graycoprops(glcm, {'Contrast', 'Correlation', 'Energy', 'Homogeneity'});
            
            glcm_contrast = mean(stats.Contrast);
            glcm_correlation = mean(stats.Correlation);
            glcm_energy = mean(stats.Energy);
            glcm_homogeneity = mean(stats.Homogeneity);
            
            % Variance GLCM
            glcm_contrast_std = std(stats.Contrast);
        catch
            glcm_contrast = 0;
            glcm_correlation = 0;
            glcm_energy = 0;
            glcm_homogeneity = 0;
            glcm_contrast_std = 0;
        end
    else
        glcm_contrast = 0;
        glcm_correlation = 0;
        glcm_energy = 0;
        glcm_homogeneity = 0;
        glcm_contrast_std = 0;
    end
    
    features = [features, glcm_contrast, glcm_correlation, glcm_energy, glcm_homogeneity, glcm_contrast_std];
    
    % ============================
    % CECHY KRAWĘDZI - KLUCZOWE DLA PĘKNIĘĆ
    % ============================
    
    if h > 3 && w > 3
        % Gradient Sobela
        [Gx, Gy] = imgradientxy(roi_gray, 'sobel');
        gradient_mag = sqrt(double(Gx).^2 + double(Gy).^2);
        
        mean_gradient = mean(gradient_mag(:));
        std_gradient = std(gradient_mag(:));
        max_gradient = max(gradient_mag(:));
        
        % Kierunek gradientu - ważny dla pęknięć (liniowe)
        gradient_dir = atan2(double(Gy), double(Gx));
        gradient_dir_std = std(gradient_dir(:));
        
        % Detekcja krawędzi Canny
        edges_img = edge(roi_gray, 'Canny');
        edge_density = sum(edges_img(:)) / area;
        
        % Liniowość krawędzi (Hough transform)
        [H_hough, ~, ~] = hough(edges_img);
        max_hough = max(H_hough(:));
        hough_linearity = max_hough / (sum(edges_img(:)) + eps);
    else
        mean_gradient = 0;
        std_gradient = 0;
        max_gradient = 0;
        gradient_dir_std = 0;
        edge_density = 0;
        hough_linearity = 0;
    end
    
    features = [features, mean_gradient, std_gradient, max_gradient, gradient_dir_std, edge_density, hough_linearity];
    
    % ============================
    % CECHY HISTOGRAMU
    % ============================
    
    [hist_counts, ~] = imhist(roi_gray, 16);
    hist_norm = hist_counts / sum(hist_counts);
    
    hist_entropy = -sum(hist_norm(hist_norm > 0) .* log2(hist_norm(hist_norm > 0)));
    hist_uniformity = sum(hist_norm.^2);
    
    % Bimodalność (dla sęków - ciemne na jasnym tle)
    [~, peak_idx] = max(hist_norm);
    hist_bimodality = std(hist_norm);
    
    features = [features, hist_entropy, hist_uniformity, hist_bimodality];
    
    % ============================
    % CECHY MORFOLOGICZNE - KLUCZOWE DLA ROZRÓŻNIENIA
    % ============================
    
    if h > 5 && w > 5
        level = graythresh(roi_gray);
        bw = imbinarize(roi_gray, level);
        
        stats_region = regionprops(bw, 'Area', 'Perimeter', 'Eccentricity', 'Solidity', ...
                                   'Extent', 'MajorAxisLength', 'MinorAxisLength', 'Orientation');
        
        if ~isempty(stats_region)
            [~, max_idx] = max([stats_region.Area]);
            
            bin_area_ratio = stats_region(max_idx).Area / area;
            bin_perimeter = stats_region(max_idx).Perimeter;
            bin_eccentricity = stats_region(max_idx).Eccentricity;  % WAŻNE: pęknięcia mają wysoką
            bin_solidity = stats_region(max_idx).Solidity;          % WAŻNE: sęki mają wysoką
            bin_extent = stats_region(max_idx).Extent;
            bin_major_axis = stats_region(max_idx).MajorAxisLength;
            bin_minor_axis = stats_region(max_idx).MinorAxisLength;
            bin_orientation = stats_region(max_idx).Orientation;
            
            % Okrągłość - KLUCZOWA dla sęków
            if bin_perimeter > 0
                bin_circularity = 4 * pi * stats_region(max_idx).Area / (bin_perimeter^2);
            else
                bin_circularity = 0;
            end
            
            % Stosunek osi - KLUCZOWY dla pęknięć
            axis_ratio = bin_major_axis / (bin_minor_axis + eps);
            
            % Compactness
            compactness = (bin_perimeter^2) / (4 * pi * stats_region(max_idx).Area + eps);
        else
            bin_area_ratio = 0;
            bin_perimeter = 0;
            bin_eccentricity = 0;
            bin_solidity = 0;
            bin_extent = 0;
            bin_major_axis = 0;
            bin_minor_axis = 0;
            bin_orientation = 0;
            bin_circularity = 0;
            axis_ratio = 1;
            compactness = 0;
        end
    else
        bin_area_ratio = 0;
        bin_perimeter = 0;
        bin_eccentricity = 0;
        bin_solidity = 0;
        bin_extent = 0;
        bin_major_axis = 0;
        bin_minor_axis = 0;
        bin_orientation = 0;
        bin_circularity = 0;
        axis_ratio = 1;
        compactness = 0;
    end
    
    features = [features, bin_area_ratio, bin_perimeter, bin_eccentricity, ...
                bin_solidity, bin_extent, bin_major_axis, bin_minor_axis, ...
                bin_orientation, bin_circularity, axis_ratio, compactness];
    
    % ============================
    % CECHY TEKSTURY LOKALNE
    % ============================
    
    if h > 3 && w > 3
        lbp_var = std2(roi_gray);
        
        % Local contrast
        local_std = stdfilt(roi_gray, ones(3));
        local_contrast_mean = mean(local_std(:));
        local_contrast_std = std(local_std(:));
    else
        lbp_var = 0;
        local_contrast_mean = 0;
        local_contrast_std = 0;
    end
    
    features = [features, lbp_var, local_contrast_mean, local_contrast_std];
    
    % Zamień NaN/Inf na 0
    features(isnan(features)) = 0;
    features(isinf(features)) = 0;
end
