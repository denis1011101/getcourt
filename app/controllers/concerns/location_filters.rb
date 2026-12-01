module LocationFilters
  extend ActiveSupport::Concern

  COUNTRY_NAMES = {
    "AD" => "Andorra",
    "AE" => "United Arab Emirates",
    "AI" => "Anguilla",
    "AL" => "Albania",
    "AM" => "Armenia",
    "AO" => "Angola",
    "AR" => "Argentina",
    "AT" => "Austria",
    "AU" => "Australia",
    "AW" => "Aruba",
    "BA" => "Bosnia and Herzegovina",
    "BB" => "Barbados",
    "BE" => "Belgium",
    "BG" => "Bulgaria",
    "BJ" => "Benin",
    "BO" => "Bolivia",
    "BR" => "Brazil",
    "BS" => "Bahamas",
    "BY" => "Belarus",
    "BZ" => "Belize",
    "CA" => "Canada",
    "CD" => "DR Congo",
    "CF" => "Central African Republic",
    "CG" => "Congo",
    "CH" => "Switzerland",
    "CL" => "Chile",
    "CM" => "Cameroon",
    "CN" => "China",
    "CO" => "Colombia",
    "CR" => "Costa Rica",
    "CU" => "Cuba",
    "CV" => "Cape Verde",
    "CW" => "Curaçao",
    "CZ" => "Czech Republic",
    "DE" => "Germany",
    "DK" => "Denmark",
    "DM" => "Dominica",
    "DO" => "Dominican Republic",
    "EC" => "Ecuador",
    "EE" => "Estonia",
    "EG" => "Egypt",
    "ES" => "Spain",
    "ET" => "Ethiopia",
    "FI" => "Finland",
    "FR" => "France",
    "GA" => "Gabon",
    "GB" => "United Kingdom",
    "GE" => "Georgia",
    "GH" => "Ghana",
    "GP" => "Guadeloupe",
    "GQ" => "Equatorial Guinea",
    "GR" => "Greece",
    "GT" => "Guatemala",
    "GY" => "Guyana",
    "HN" => "Honduras",
    "HR" => "Croatia",
    "HT" => "Haiti",
    "HU" => "Hungary",
    "ID" => "Indonesia",
    "IE" => "Ireland",
    "IL" => "Israel",
    "IN" => "India",
    "IT" => "Italy",
    "JM" => "Jamaica",
    "JP" => "Japan",
    "KE" => "Kenya",
    "KG" => "Kyrgyzstan",
    "KR" => "South Korea",
    "KZ" => "Kazakhstan",
    "LB" => "Lebanon",
    "LK" => "Sri Lanka",
    "LR" => "Liberia",
    "MA" => "Morocco",
    "MC" => "Monaco",
    "MD" => "Moldova",
    "MK" => "North Macedonia",
    "MT" => "Malta",
    "MX" => "Mexico",
    "MY" => "Malaysia",
    "MZ" => "Mozambique",
    "NA" => "Namibia",
    "NG" => "Nigeria",
    "NI" => "Nicaragua",
    "NL" => "Netherlands",
    "NO" => "Norway",
    "NP" => "Nepal",
    "NZ" => "New Zealand",
    "PA" => "Panama",
    "PE" => "Peru",
    "PG" => "Papua New Guinea",
    "PH" => "Philippines",
    "PK" => "Pakistan",
    "PL" => "Poland",
    "PR" => "Puerto Rico",
    "PT" => "Portugal",
    "PY" => "Paraguay",
    "QA" => "Qatar",
    "RS" => "Serbia",
    "RU" => "Russia",
    "SE" => "Sweden",
    "SG" => "Singapore",
    "SJ" => "Svalbard and Jan Mayen",
    "SK" => "Slovakia",
    "SL" => "Sierra Leone",
    "SO" => "Somalia",
    "SR" => "Suriname",
    "SS" => "South Sudan",
    "ST" => "Sao Tome and Principe",
    "SV" => "El Salvador",
    "TD" => "Chad",
    "TG" => "Togo",
    "TH" => "Thailand",
    "TN" => "Tunisia",
    "TR" => "Turkey",
    "TW" => "Taiwan",
    "TZ" => "Tanzania",
    "UA" => "Ukraine",
    "US" => "United States",
    "UY" => "Uruguay",
    "UZ" => "Uzbekistan",
    "VC" => "Saint Vincent and the Grenadines",
    "VE" => "Venezuela",
    "VU" => "Vanuatu",
    "XK" => "Kosovo",
    "ZA" => "South Africa",
    "ZW" => "Zimbabwe"
  }.reverse_merge(TZInfo::Country.all.to_h { |country| [ country.code, country.name ] }).freeze

  # Геокодер иногда отдаёт район города или название, которого нет в справочнике
  # City («T'bilisi», «Wien», «Beograd» — так Nominatim пишет их даже с
  # accept-language=en), — тогда страну подставляем вручную. Без записи здесь
  # у такого города нет страны, а значит и своей страницы: адрес вида
  # /courts/georgia/t-bilisi отвечает 404. Сюда же попадают тёзки, у которых
  # справочник выбирает не ту страну: «Moskva» в нём есть только в Таджикистане,
  # «Roma» — в Лесото, и корты уезжали в /courts/tj и /courts/ls.
  CITY_COUNTRY_OVERRIDES = {
    "Acapulco" => "MX",
    "Amphoe Pak Kret" => "TH",
    "Beograd" => "RS",
    "Chaoyang District" => "CN",
    "Fatih" => "TR",
    "Futian District" => "CN",
    "Greater London" => "GB",
    "Hlavní město Praha" => "CZ",
    "Hua Hin City Municipality" => "TH",
    "Jiang'an District" => "CN",
    "Klagenfurt" => "AT",
    "Koto" => "JP",
    "Koto City" => "JP",
    "Las Condes" => "CL",
    "Montreal" => "CA",
    "Moscow" => "RU",
    "Moskva" => "RU",
    "Nan Chang Shi" => "CN",
    "New York" => "US",
    "Pak Kret City Municipality" => "TH",
    "Palilula Urban Municipality" => "RS",
    "Pudong" => "CN",
    "Queens County" => "US",
    "Roma" => "IT",
    "Sankt-Peterburg" => "RU",
    "Shen Zhen Shi" => "CN",
    "T'bilisi" => "GE",
    "Tambon Hua Hin" => "TH",
    "Torino" => "IT",
    "Wien" => "AT",
    "Yuexiu District" => "CN",
    "Zhu Hai Shi" => "CN",
    "Тоshkent" => "UZ"
  }.freeze

  included do
    helper_method :country_name_for, :location_filter_labels, :country_cities_map_for_select,
                  :city_country_map_for, :normalized_city
  end

  private

  def prepare_location_filters(city_names, cities_by_country: nil)
    city_names = Array(city_names).map(&:to_s).reject(&:blank?).uniq.sort
    @all_cities = city_names
    cities_by_country ||= city_country_map_for(city_names).group_by(&:last).transform_values { |pairs| pairs.map(&:first) }
    @filter_cities_by_country = cities_by_country.transform_values { |names| names.uniq.sort }

    @country_names_by_code = @filter_cities_by_country.keys.compact.sort.each_with_object({}) do |country_code, names|
      names[country_code] = country_name_for(country_code)
    end
    @countries = @country_names_by_code.map { |country_code, country_name| [ country_name, country_code ] }.sort_by(&:first)
    @cities = params[:country].present? ? cities_for_country(params[:country]) : city_names
  end

  # Города-тёзки живут в разных странах, поэтому берём самый населённый (City),
  # а районы и альтернативные написания добираем из CITY_COUNTRY_OVERRIDES.
  def city_country_map_for(city_names)
    city_names = Array(city_names).map(&:to_s).reject(&:blank?).uniq
    return {} if city_names.empty?

    City.country_codes_for(city_names).merge(CITY_COUNTRY_OVERRIDES.slice(*city_names))
  end

  def cities_for_country(country_code)
    @filter_cities_by_country.fetch(country_code, [])
  end

  def country_name_for(country_code)
    COUNTRY_NAMES[country_code.to_s] || country_code.to_s
  end

  def location_filter_labels(country_code = params[:country], city_name = params[:city])
    labels = []
    labels << country_name_for(country_code) if country_code.present?
    labels << city_name if city_name.present?
    labels
  end

  def normalized_city(value)
    City.normalize_name(value)
  end

  def city_aliases_for(city_name)
    City.alias_names_for(city_name)
  end

  def country_cities_map_for_select
    @filter_cities_by_country.merge("" => @all_cities)
  end
end
