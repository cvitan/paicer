"""Base integration interface."""


class WorkoutIntegration:
    """Abstract base class for workout integrations."""

    def authenticate(self):
        """Authenticate with the service."""
        raise NotImplementedError

    def read_account_units(self):
        """Load the units the athlete's account displays weights in."""
        raise NotImplementedError

    def upload_workout(self, workout_data: dict) -> str:
        """Upload a workout.

        Args:
            workout_data: Provider-specific workout structure

        Returns:
            workout_id: Provider's workout ID
        """
        raise NotImplementedError

    def schedule_workout(self, workout_id: str, date: str):
        """Schedule a workout to a specific date.

        Args:
            workout_id: Provider's workout ID
            date: Date in YYYY-MM-DD format
        """
        raise NotImplementedError

    def existing_workouts(self, names):
        """Return unique existing IDs indexed by requested name."""
        raise NotImplementedError

    def delete_by_id(self, workout_id):
        """Delete one previously identified workout."""
        raise NotImplementedError
