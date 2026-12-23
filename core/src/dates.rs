//! Plan dates. A day is a number: how many days it lies after 1970-01-01.
use crate::yaml::real_date;

const MONTHS: [&str; 12] =
    ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

#[derive(Clone, Copy, PartialEq, PartialOrd)]
pub struct Day(i64);

impl Day {
    /// Read `2026-01-05`. The schema has already checked its shape.
    pub fn read(text: &str) -> Option<Day> {
        let mut parts = text.splitn(3, '-').map(|part| part.parse().ok());
        let (year, month, day) = (parts.next()??, parts.next()??, parts.next()??);
        real_date(year, month, day).then(|| Day::new(year, month, day))
    }

    /// Counting years from March puts the leap day last, so months need no table.
    fn new(year: i64, month: i64, day: i64) -> Day {
        let year = year - (month <= 2) as i64;
        let (cycle, of_cycle) = (year.div_euclid(400), year.rem_euclid(400));
        let of_year = (153 * ((month + 9) % 12) + 2) / 5 + day - 1;
        let days = of_cycle * 365 + of_cycle / 4 - of_cycle / 100 + of_year;
        Day(cycle * 146_097 + days - 719_468)
    }

    fn parts(self) -> (i64, usize, i64) {
        let days = self.0 + 719_468;
        let (cycle, day) = (days.div_euclid(146_097), days.rem_euclid(146_097));
        let year = (day - day / 1460 + day / 36_524 - day / 146_096) / 365;
        let of_year = day - (365 * year + year / 4 - year / 100);
        let month = (5 * of_year + 2) / 153;
        let date = of_year - (153 * month + 2) / 5 + 1;
        let month = if month < 10 { month + 3 } else { month - 9 };
        (year + cycle * 400 + (month <= 2) as i64, month as usize, date)
    }

    pub fn plus(self, days: i64) -> Day {
        Day(self.0 + days)
    }

    /// Python and the plan format have no year 10000.
    pub fn exists(self) -> bool {
        self <= Day::new(9999, 12, 31)
    }

    /// Plans start on the first Monday on or after their start date.
    pub fn next_monday(self) -> Day {
        // 1970-01-01 was a Thursday, so day 4 was a Monday.
        self.plus((4 - self.0).rem_euclid(7))
    }

    /// `2026-01-05`
    pub fn iso(self) -> String {
        let (year, month, day) = self.parts();
        format!("{year:04}-{month:02}-{day:02}")
    }

    /// `Jan 5`
    pub fn short(self) -> String {
        let (_, month, day) = self.parts();
        format!("{} {day}", MONTHS[month - 1])
    }
}

/// `Feb 23 – Mar 1`, or `Mar 2 – 8` within one month.
pub fn week_range(start: Day, end: Day) -> String {
    if start.parts().1 == end.parts().1 {
        format!("{} – {}", start.short(), end.parts().2)
    } else {
        phase_range(start, end)
    }
}

/// `Mar 9 – Mar 15`
pub fn phase_range(start: Day, end: Day) -> String {
    format!("{} – {}", start.short(), end.short())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_day_of_four_centuries_follows_the_one_before() {
        let (mut day, mut expected) = (Day::read("1999-12-31").unwrap(), (1999, 12, 31));
        for _ in 0..146_097 {
            let (year, month, date) = expected;
            expected = if real_date(year, month, date + 1) {
                (year, month, date + 1)
            } else if month < 12 {
                (year, month + 1, 1)
            } else {
                (year + 1, 1, 1)
            };
            day = day.plus(1);
            let (year, month, date) = day.parts();
            assert_eq!((year, month as i64, date), expected);
            assert!(Day::read(&day.iso()) == Some(day));
        }
    }

    #[test]
    fn mondays() {
        for (start, monday) in [
            ("2026-01-05", "2026-01-05"),
            ("2026-01-06", "2026-01-12"),
            ("2026-01-11", "2026-01-12"),
            ("0001-01-01", "0001-01-01"),
            ("1969-12-30", "1970-01-05"),
        ] {
            assert_eq!(Day::read(start).unwrap().next_monday().iso(), monday);
        }
        assert!(Day::read("9999-12-31").unwrap().exists());
        assert!(!Day::read("9999-12-31").unwrap().plus(1).exists());
    }
}
