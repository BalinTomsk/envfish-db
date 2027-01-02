-- historical/script02_mlWeather.sql. Run on a scratch server after that script; rolls its rows back.
USE historical;
START TRANSACTION;

CALL sp_ml_weather_day_save('TEST', 'W0', 'm', '[{"d":"2026-01-01","precip":1.5,"msl":1010,"temp":null}]', @n);
CALL sp_ml_weather_day_save('TEST', 'W0', 'm', '[{"d":"2026-01-01","precip":2.5,"msl":1011,"temp":20}]', @n);
SELECT IF(@n = 1 AND COUNT(*) = 1 AND SUM(precip_mm) = 2.5 AND SUM(temperature_c) = 20 AND SUM(rain_mm) IS NULL,
          'PASS', 'FAIL') AS day_is_replaced_and_nulls_stay
  FROM v_ml_weather_day WHERE mli = 'TEST';

CALL sp_ml_weather_forecast_save('TEST', 'W0', '2026-01-01', 'm', '[{"d":"2026-01-02","precip":3,"msl":1012}]', @n);
CALL sp_ml_weather_forecast_save('TEST', 'W0', '2026-01-02', 'm', '[{"d":"2026-01-02","precip":4,"msl":1013}]', @n);
SELECT IF(COUNT(*) = 2 AND SUM(precip_mm) = 7, 'PASS', 'FAIL') AS every_issue_day_is_kept
  FROM v_ml_weather_forecast WHERE mli = 'TEST';

ROLLBACK;
