import calendar
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from typing import Any

import numpy as np
from sklearn.ensemble import IsolationForest

_MIN_ANOMALY_HISTORY = 20
_MAD_Z_THRESHOLD = 3.0


def _parse_datetime(value: Any) -> datetime | None:
    """Parse ISO string, epoch timestamp, or datetime into a UTC datetime."""
    if isinstance(value, datetime):
        return value if value.tzinfo is not None else value.replace(tzinfo=timezone.utc)
    if isinstance(value, (int, float)):
        return datetime.fromtimestamp(float(value), tz=timezone.utc)
    if isinstance(value, str) and value.strip():
        raw = value.strip().replace("Z", "+00:00")
        try:
            dt = datetime.fromisoformat(raw)
            return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


def _tx_id(tx: dict[str, Any]) -> str:
    return str(tx.get("transactionId") or tx.get("_id") or tx.get("id") or "")


def detect_anomalies(transactions: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Detect anomalous transactions using per-category MAD z-score and IsolationForest."""
    if len(transactions) < _MIN_ANOMALY_HISTORY:
        return []

    amounts = np.array([float(tx.get("amount", 0.0)) for tx in transactions], dtype=float)
    categories = [str(tx.get("category") or "Uncategorized") for tx in transactions]

    features: list[list[float]] = []
    for tx, amount in zip(transactions, amounts):
        dt = _parse_datetime(tx.get("occurredAt"))
        hour = float(dt.hour) if dt else 12.0
        day_of_week = float(dt.weekday()) if dt else 0.0
        features.append([amount, hour, day_of_week])

    X = np.array(features, dtype=float)
    iso_forest = IsolationForest(contamination="auto", random_state=42)
    iso_preds = iso_forest.fit_predict(X)

    cat_amounts: dict[str, list[float]] = defaultdict(list)
    for cat, amt in zip(categories, amounts):
        cat_amounts[cat].append(amt)

    cat_stats: dict[str, tuple[float, float]] = {}
    for cat, vals in cat_amounts.items():
        arr = np.array(vals, dtype=float)
        median = float(np.median(arr))
        mad = float(np.median(np.abs(arr - median)))
        cat_stats[cat] = (median, mad)

    results: list[dict[str, Any]] = []
    for idx, tx in enumerate(transactions):
        amt = float(amounts[idx])
        cat = categories[idx]
        median, mad = cat_stats[cat]

        is_mad_anomaly = False
        reason: str | None = None

        if len(cat_amounts[cat]) >= 3:
            if mad > 0:
                z_score = abs(amt - median) / (1.4826 * mad)
                if z_score > _MAD_Z_THRESHOLD:
                    is_mad_anomaly = True
            else:
                # Fallback when >=50% of values in category are identical (MAD == 0)
                arr = np.array(cat_amounts[cat], dtype=float)
                mean_ad = float(np.mean(np.abs(arr - median)))
                if mean_ad > 0:
                    z_score = abs(amt - median) / (1.2533 * mean_ad)
                    if z_score > _MAD_Z_THRESHOLD:
                        is_mad_anomaly = True
                elif median > 0 and amt > median * 2.5:
                    is_mad_anomaly = True

        is_iforest_anomaly = int(iso_preds[idx]) == -1
        is_anomaly = is_mad_anomaly or is_iforest_anomaly

        if is_mad_anomaly:
            if median > 0 and amt > median:
                ratio = amt / median
                reason = f"{ratio:.1f}x higher than your usual {cat} spend"
            else:
                reason = f"Unusual {cat} transaction amount"
        elif is_iforest_anomaly:
            reason = f"Unusual {cat} transaction pattern (amount/time)"

        results.append(
            {
                "transactionId": _tx_id(tx),
                "isAnomaly": is_anomaly,
                "anomalyReason": reason,
            }
        )

    return results


def forecast_monthly_expense(
    transactions: list[dict[str, Any]],
    reference_date: Any = None,
) -> dict[str, Any]:
    """Forecast total monthly debit expense using daily run-rate or weighted moving average."""
    ref_dt = _parse_datetime(reference_date) or datetime.now(timezone.utc)
    current_ym = (ref_dt.year, ref_dt.month)
    days_in_month = calendar.monthrange(ref_dt.year, ref_dt.month)[1]
    days_elapsed = max(ref_dt.day, 1)

    monthly_totals: dict[tuple[int, int], float] = defaultdict(float)
    for tx in transactions:
        if str(tx.get("direction", "debit")).lower() != "debit":
            continue
        dt = _parse_datetime(tx.get("occurredAt"))
        if dt is None:
            continue
        ym = (dt.year, dt.month)
        if ym > current_ym:
            continue
        monthly_totals[ym] += float(tx.get("amount", 0.0))

    current_spend = monthly_totals.get(current_ym, 0.0)
    past_months = sorted(ym for ym in monthly_totals if ym < current_ym)
    pacing_projection = (current_spend / days_elapsed) * days_in_month

    if len(past_months) < 2:
        projected_total = pacing_projection
        method = "daily_run_rate"
    else:
        past_spends = [monthly_totals[ym] for ym in past_months]
        weights = list(range(1, len(past_spends) + 1))
        wma = sum(w * s for w, s in zip(weights, past_spends)) / sum(weights)
        progress = days_elapsed / days_in_month
        projected_total = (1.0 - progress) * wma + progress * pacing_projection
        method = "weighted_moving_average"

    return {
        "projectedTotal": round(float(projected_total), 2),
        "currentSpend": round(float(current_spend), 2),
        "daysElapsed": int(days_elapsed),
        "daysInMonth": int(days_in_month),
        "method": method,
    }


def detect_subscriptions(transactions: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Cluster recurring debit transactions by merchantNormalized into subscriptions."""
    grouped: dict[str, list[tuple[datetime, float, str]]] = defaultdict(list)

    for tx in transactions:
        if str(tx.get("direction", "debit")).lower() != "debit":
            continue
        merchant = str(tx.get("merchantNormalized") or "").strip()
        if not merchant or merchant.lower() == "unknown":
            continue
        dt = _parse_datetime(tx.get("occurredAt"))
        if dt is None:
            continue
        amount = float(tx.get("amount", 0.0))
        if amount <= 0:
            continue
        grouped[merchant].append((dt, amount, _tx_id(tx)))

    subscriptions: list[dict[str, Any]] = []
    for merchant, entries in grouped.items():
        if len(entries) < 2:
            continue

        entries.sort(key=lambda item: item[0])
        intervals = [
            (entries[i][0] - entries[i - 1][0]).total_seconds() / 86400.0
            for i in range(1, len(entries))
        ]
        avg_interval = sum(intervals) / len(intervals)

        is_monthly = 25.0 <= avg_interval <= 35.0 and all(
            25.0 <= iv <= 35.0 for iv in intervals
        )
        is_weekly = 6.0 <= avg_interval <= 8.0 and all(
            6.0 <= iv <= 8.0 for iv in intervals
        )
        if not (is_monthly or is_weekly):
            continue

        amounts = [item[1] for item in entries]
        avg_amount = sum(amounts) / len(amounts)
        max_deviation = max(abs(a - avg_amount) / avg_amount for a in amounts)
        if max_deviation > 0.10:
            continue

        cadence_days = round(avg_interval)
        last_dt = entries[-1][0]
        next_expected = (last_dt + timedelta(days=cadence_days)).isoformat()
        confidence = max(0.5, min(0.99, 0.75 + 0.05 * len(entries) - max_deviation))

        subscriptions.append(
            {
                "merchantNormalized": merchant,
                "averageAmount": round(float(avg_amount), 2),
                "cadenceDays": int(cadence_days),
                "nextExpectedDate": next_expected,
                "confidence": round(float(confidence), 2),
                "transactionIds": [item[2] for item in entries],
            }
        )

    return subscriptions
